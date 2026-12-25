import Foundation

struct JSONObjectMember: Equatable, Sendable {
    let key: String
    let value: JSONDocumentValue
}

indirect enum JSONDocumentValue: Equatable, Sendable {
    case object([JSONObjectMember])
    case array([JSONDocumentValue])
    case string(String)
    case number(String)
    case bool(Bool)
    case null

    var objectMembers: [JSONObjectMember]? {
        if case .object(let members) = self { return members }
        return nil
    }

    var arrayElements: [JSONDocumentValue]? {
        if case .array(let elements) = self { return elements }
        return nil
    }

    var stringValue: String? {
        if case .string(let value) = self { return value }
        return nil
    }

    var isContainer: Bool {
        switch self {
        case .object, .array: return true
        default: return false
        }
    }

    func toFoundationObject() -> Any {
        switch self {
        case .object(let members):
            var dict: [String: Any] = [:]
            dict.reserveCapacity(members.count)
            for member in members {
                dict[member.key] = member.value.toFoundationObject()
            }
            return dict
        case .array(let elements):
            return elements.map { $0.toFoundationObject() }
        case .string(let value):
            return value
        case .number(let lexeme):
            if !lexeme.contains("."), !lexeme.contains("e"), !lexeme.contains("E") {
                if let intVal = Int64(lexeme) { return NSNumber(value: intVal) }
                if let uintVal = UInt64(lexeme) { return NSNumber(value: uintVal) }
            }
            return NSNumber(value: Double(lexeme) ?? 0)
        case .bool(let value):
            return NSNumber(value: value)
        case .null:
            return NSNull()
        }
    }

    static func fromFoundationObject(_ object: Any) -> JSONDocumentValue {
        if object is NSNull { return .null }
        if let number = object as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return .bool(number.boolValue)
            }
            return .number(number.stringValue)
        }
        if let string = object as? String { return .string(string) }
        if let array = object as? [Any] { return .array(array.map(fromFoundationObject)) }
        if let dict = object as? [String: Any] {
            let members = dict.keys.sorted().compactMap { key in
                dict[key].map { JSONObjectMember(key: key, value: fromFoundationObject($0)) }
            }
            return .object(members)
        }
        return .string(String(describing: object))
    }
}

struct JSONFormatOptions: Equatable, Sendable {
    enum Indent: String, CaseIterable, Identifiable, Sendable {
        case twoSpaces
        case fourSpaces
        case tab

        var id: String { rawValue }

        var string: String {
            switch self {
            case .twoSpaces: return "  "
            case .fourSpaces: return "    "
            case .tab: return "\t"
            }
        }

        var badgeLabel: String {
            switch self {
            case .twoSpaces: return "2sp"
            case .fourSpaces: return "4sp"
            case .tab: return "Tab"
            }
        }
    }

    var indent: Indent = .twoSpaces
    var sortKeys = false
}

/// Strict RFC 8259 parser preserving key order, exact numeric lexemes, and UTF-16 error offsets.
struct JSONParser {
    private static let maxDepth = 512

    private let bytes: [UInt8]
    private var index = 0
    private var utf16 = 0
    private var line = 1
    private var column = 1

    private init(_ text: String) {
        self.bytes = Array(text.utf8)
    }

    static func parse(_ text: String) throws -> JSONDocumentValue {
        var parser = JSONParser(text)
        parser.skipWhitespace()
        guard parser.index < parser.bytes.count else {
            throw parser.error("Empty JSON input")
        }
        let value = try parser.parseValue(depth: 0)
        parser.skipWhitespace()
        guard parser.index == parser.bytes.count else {
            throw parser.error("Unexpected trailing content")
        }
        return value
    }

    private mutating func parseValue(depth: Int) throws -> JSONDocumentValue {
        guard depth <= Self.maxDepth else { throw error("Maximum nesting depth exceeded") }
        skipWhitespace()
        guard index < bytes.count else { throw error("Unexpected end of JSON input") }
        let byte = bytes[index]
        switch byte {
        case 0x7B: return try parseObject(depth: depth + 1)
        case 0x5B: return try parseArray(depth: depth + 1)
        case 0x22: return .string(try parseString())
        case 0x74: return try parseLiteral("true", as: .bool(true))
        case 0x66: return try parseLiteral("false", as: .bool(false))
        case 0x6E: return try parseLiteral("null", as: .null)
        case 0x2D, 0x30...0x39: return .number(try parseNumber())
        case 0x27: throw error("Single-quoted strings are not valid JSON")
        case 0x2F: throw error("Comments are not allowed in JSON")
        default: throw error("Unexpected character")
        }
    }

    private mutating func parseObject(depth: Int) throws -> JSONDocumentValue {
        advanceASCII()
        skipWhitespace()
        var members: [JSONObjectMember] = []
        if peek() == 0x7D {
            advanceASCII()
            return .object(members)
        }
        while true {
            skipWhitespace()
            guard let byte = peek() else { throw error("Unterminated object") }
            if byte == 0x7D { throw error("Trailing comma") }
            if byte == 0x27 { throw error("Single-quoted keys are not valid JSON") }
            if byte == 0x2F { throw error("Comments are not allowed in JSON") }
            guard byte == 0x22 else { throw error("Expected property name in double quotes") }
            let key = try parseString()
            skipWhitespace()
            guard peek() == 0x3A else { throw error("Expected ':' after object key") }
            advanceASCII()
            let value = try parseValue(depth: depth)
            members.append(JSONObjectMember(key: key, value: value))
            skipWhitespace()
            guard let next = peek() else { throw error("Unterminated object") }
            if next == 0x2C {
                advanceASCII()
                continue
            }
            if next == 0x7D {
                advanceASCII()
                return .object(members)
            }
            throw error("Expected ',' or '}' in object")
        }
    }

    private mutating func parseArray(depth: Int) throws -> JSONDocumentValue {
        advanceASCII()
        skipWhitespace()
        var elements: [JSONDocumentValue] = []
        if peek() == 0x5D {
            advanceASCII()
            return .array(elements)
        }
        while true {
            skipWhitespace()
            guard let byte = peek() else { throw error("Unterminated array") }
            if byte == 0x5D { throw error("Trailing comma") }
            let element = try parseValue(depth: depth)
            elements.append(element)
            skipWhitespace()
            guard let next = peek() else { throw error("Unterminated array") }
            if next == 0x2C {
                advanceASCII()
                continue
            }
            if next == 0x5D {
                advanceASCII()
                return .array(elements)
            }
            throw error("Expected ',' or ']' in array")
        }
    }

    private mutating func parseString() throws -> String {
        advanceASCII()
        var result = ""
        var chunkStart = index
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x22 {
                if chunkStart < index {
                    result.append(String(bytes: bytes[chunkStart..<index], encoding: .utf8) ?? "")
                }
                advanceASCII()
                return result
            }
            if byte == 0x5C {
                if chunkStart < index {
                    result.append(String(bytes: bytes[chunkStart..<index], encoding: .utf8) ?? "")
                }
                advanceASCII()
                result.append(try parseEscape())
                chunkStart = index
                continue
            }
            if byte < 0x20 {
                throw error("Unescaped control character in string")
            }
            advanceScalar()
        }
        throw error("Unterminated string")
    }

    private mutating func parseEscape() throws -> String {
        guard let esc = peek() else { throw error("Unterminated escape sequence") }
        switch esc {
        case 0x22: advanceASCII(); return "\""
        case 0x5C: advanceASCII(); return "\\"
        case 0x2F: advanceASCII(); return "/"
        case 0x62: advanceASCII(); return "\u{08}"
        case 0x66: advanceASCII(); return "\u{0C}"
        case 0x6E: advanceASCII(); return "\n"
        case 0x72: advanceASCII(); return "\r"
        case 0x74: advanceASCII(); return "\t"
        case 0x75:
            advanceASCII()
            let high = try parseHex4()
            if (0xD800...0xDBFF).contains(high) {
                guard peek() == 0x5C, index + 1 < bytes.count, bytes[index + 1] == 0x75 else {
                    throw error("Unpaired UTF-16 high surrogate")
                }
                advanceASCII()
                advanceASCII()
                let low = try parseHex4()
                guard (0xDC00...0xDFFF).contains(low) else {
                    throw error("Invalid UTF-16 low surrogate")
                }
                let codePoint = 0x10000 + ((UInt32(high) - 0xD800) << 10) + (UInt32(low) - 0xDC00)
                guard let scalar = Unicode.Scalar(codePoint) else {
                    throw error("Invalid Unicode scalar")
                }
                return String(scalar)
            }
            if (0xDC00...0xDFFF).contains(high) {
                throw error("Unexpected UTF-16 low surrogate")
            }
            guard let scalar = Unicode.Scalar(high) else {
                throw error("Invalid Unicode escape")
            }
            return String(scalar)
        default:
            throw error("Invalid escape sequence")
        }
    }

    private mutating func parseHex4() throws -> UInt16 {
        guard index + 4 <= bytes.count else { throw error("Incomplete \\u escape sequence") }
        var value: UInt16 = 0
        for _ in 0..<4 {
            let b = bytes[index]
            let digit: UInt16
            switch b {
            case 0x30...0x39: digit = UInt16(b - 0x30)
            case 0x41...0x46: digit = UInt16(b - 0x41 + 10)
            case 0x61...0x66: digit = UInt16(b - 0x61 + 10)
            default: throw error("Invalid hexadecimal digit in \\u escape")
            }
            value = (value << 4) | digit
            advanceASCII()
        }
        return value
    }

    private mutating func parseNumber() throws -> String {
        let start = index
        if peek() == 0x2D { advanceASCII() }
        guard let first = peek() else { throw error("Invalid number") }
        if first == 0x30 {
            advanceASCII()
            if let next = peek(), (0x30...0x39).contains(next) {
                throw error("Leading zeros are not allowed")
            }
        } else if (0x31...0x39).contains(first) {
            while let d = peek(), (0x30...0x39).contains(d) { advanceASCII() }
        } else {
            throw error("Invalid number")
        }
        if peek() == 0x2E {
            advanceASCII()
            guard let frac = peek(), (0x30...0x39).contains(frac) else {
                throw error("Expected digit after decimal point")
            }
            while let d = peek(), (0x30...0x39).contains(d) { advanceASCII() }
        }
        if let exp = peek(), exp == 0x65 || exp == 0x45 {
            advanceASCII()
            if let sign = peek(), sign == 0x2B || sign == 0x2D { advanceASCII() }
            guard let expDigit = peek(), (0x30...0x39).contains(expDigit) else {
                throw error("Expected digit in exponent")
            }
            while let d = peek(), (0x30...0x39).contains(d) { advanceASCII() }
        }
        return String(bytes: bytes[start..<index], encoding: .utf8) ?? ""
    }

    private mutating func parseLiteral(_ expected: String, as value: JSONDocumentValue) throws -> JSONDocumentValue {
        for byte in expected.utf8 {
            guard peek() == byte else { throw error("Invalid token") }
            advanceASCII()
        }
        return value
    }

    private mutating func skipWhitespace() {
        while index < bytes.count {
            let byte = bytes[index]
            if byte == 0x20 || byte == 0x09 || byte == 0x0D {
                advanceASCII()
            } else if byte == 0x0A {
                index += 1
                utf16 += 1
                line += 1
                column = 1
            } else {
                break
            }
        }
    }

    private func peek() -> UInt8? {
        index < bytes.count ? bytes[index] : nil
    }

    private mutating func advanceASCII() {
        index += 1
        utf16 += 1
        column += 1
    }

    private mutating func advanceScalar() {
        let lead = bytes[index]
        if lead < 0x80 {
            advanceASCII()
            return
        }
        let length: Int
        if lead & 0xE0 == 0xC0 {
            length = 2
        } else if lead & 0xF0 == 0xE0 {
            length = 3
        } else if lead & 0xF8 == 0xF0 {
            length = 4
        } else {
            length = 1
        }
        index = min(bytes.count, index + length)
        utf16 += length == 4 ? 2 : 1
        column += 1
    }

    private func error(_ message: String) -> JSONToolError {
        JSONToolError(message: message, line: line, column: column, utf16Offset: utf16)
    }
}

enum JSONSerializer {
    static func format(_ value: JSONDocumentValue, options: JSONFormatOptions = JSONFormatOptions()) -> String {
        var out = ""
        write(value, into: &out, depth: 0, indent: options.indent.string, sortKeys: options.sortKeys)
        return out
    }

    static func compact(_ value: JSONDocumentValue, sortKeys: Bool = false) -> String {
        var out = ""
        write(value, into: &out, depth: 0, indent: nil, sortKeys: sortKeys)
        return out
    }

    static func escapeString(_ value: String) -> String {
        var out = "\""
        out.reserveCapacity(value.count + 2)
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x22: out.append("\\\"")
            case 0x5C: out.append("\\\\")
            case 0x08: out.append("\\b")
            case 0x0C: out.append("\\f")
            case 0x0A: out.append("\\n")
            case 0x0D: out.append("\\r")
            case 0x09: out.append("\\t")
            case 0x00..<0x20:
                out.append(String(format: "\\u%04x", scalar.value))
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        out.append("\"")
        return out
    }

    private static func write(
        _ value: JSONDocumentValue, into out: inout String, depth: Int, indent: String?, sortKeys: Bool
    ) {
        switch value {
        case .string(let text):
            out.append(escapeString(text))
        case .number(let lexeme):
            out.append(lexeme)
        case .bool(let flag):
            out.append(flag ? "true" : "false")
        case .null:
            out.append("null")
        case .object(let members):
            guard !members.isEmpty else { out.append("{}"); return }
            let ordered = sortKeys ? members.sorted { $0.key < $1.key } : members
            guard let indent else {
                out.append("{")
                for (offset, member) in ordered.enumerated() {
                    if offset > 0 { out.append(",") }
                    out.append(escapeString(member.key))
                    out.append(":")
                    write(member.value, into: &out, depth: 0, indent: nil, sortKeys: sortKeys)
                }
                out.append("}")
                return
            }
            let childPad = String(repeating: indent, count: depth + 1)
            let closePad = String(repeating: indent, count: depth)
            out.append("{\n")
            for (offset, member) in ordered.enumerated() {
                if offset > 0 { out.append(",\n") }
                out.append(childPad)
                out.append(escapeString(member.key))
                out.append(": ")
                write(member.value, into: &out, depth: depth + 1, indent: indent, sortKeys: sortKeys)
            }
            out.append("\n")
            out.append(closePad)
            out.append("}")
        case .array(let elements):
            guard !elements.isEmpty else { out.append("[]"); return }
            guard let indent else {
                out.append("[")
                for (offset, element) in elements.enumerated() {
                    if offset > 0 { out.append(",") }
                    write(element, into: &out, depth: 0, indent: nil, sortKeys: sortKeys)
                }
                out.append("]")
                return
            }
            let childPad = String(repeating: indent, count: depth + 1)
            let closePad = String(repeating: indent, count: depth)
            out.append("[\n")
            for (offset, element) in elements.enumerated() {
                if offset > 0 { out.append(",\n") }
                out.append(childPad)
                write(element, into: &out, depth: depth + 1, indent: indent, sortKeys: sortKeys)
            }
            out.append("\n")
            out.append(closePad)
            out.append("]")
        }
    }
}

enum JSONRepair {
    static func repair(_ text: String, options: JSONFormatOptions = JSONFormatOptions()) -> String? {
        var working = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if working.hasPrefix("\u{FEFF}") { working.removeFirst() }
        guard !working.isEmpty else { return nil }
        if let unescaped = try? JSONTool.unescape(working),
            let value = try? JSONParser.parse(unescaped),
            value.isContainer
        {
            return JSONSerializer.format(value, options: options)
        }
        let cleaned = removeTrailingCommas(normalizeRelaxedTokens(JSONTool.stripComments(working)))
        guard let value = try? JSONParser.parse(cleaned) else { return nil }
        return JSONSerializer.format(value, options: options)
    }

    private static func normalizeRelaxedTokens(_ text: String) -> String {
        var out = ""
        out.reserveCapacity(text.count)
        let chars = Array(text)
        var i = 0
        var lastSignificant: Character?

        while i < chars.count {
            let ch = chars[i]
            if ch == "\"" {
                let (token, next) = readQuoted(chars, from: i, quote: "\"")
                out.append(token)
                lastSignificant = "\""
                i = next
                continue
            }
            if ch == "'" {
                let (token, next) = readQuoted(chars, from: i, quote: "'")
                out.append(token)
                lastSignificant = "\""
                i = next
                continue
            }
            if isIdentStart(ch) {
                let start = i
                i += 1
                while i < chars.count && isIdentContinue(chars[i]) { i += 1 }
                let word = String(chars[start..<i])
                var lookahead = i
                while lookahead < chars.count && chars[lookahead].isWhitespace { lookahead += 1 }
                if lastSignificant == "{" || lastSignificant == ",",
                    lookahead < chars.count, chars[lookahead] == ":"
                {
                    out.append(JSONSerializer.escapeString(word))
                    lastSignificant = "\""
                } else {
                    switch word {
                    case "True": out.append("true")
                    case "False": out.append("false")
                    case "None", "undefined": out.append("null")
                    default: out.append(word)
                    }
                    lastSignificant = word.last
                }
                continue
            }
            out.append(ch)
            if !ch.isWhitespace { lastSignificant = ch }
            i += 1
        }
        return out
    }

    private static func readQuoted(
        _ chars: [Character], from start: Int, quote: Character
    ) -> (String, Int) {
        var out = "\""
        var i = start + 1
        while i < chars.count {
            let ch = chars[i]
            if ch == "\\" && i + 1 < chars.count {
                let next = chars[i + 1]
                if quote == "'" && next == "'" {
                    out.append("'")
                } else {
                    out.append("\\")
                    out.append(next)
                }
                i += 2
                continue
            }
            if ch == quote {
                out.append("\"")
                return (out, i + 1)
            }
            switch ch {
            case "\"": out.append("\\\"")
            case "\n": out.append("\\n")
            case "\r": out.append("\\r")
            case "\t": out.append("\\t")
            default: out.append(ch)
            }
            i += 1
        }
        out.append("\"")
        return (out, chars.count)
    }

    private static func removeTrailingCommas(_ text: String) -> String {
        let chars = Array(text)
        var out: [Character] = []
        out.reserveCapacity(chars.count)
        var inString = false
        var escaped = false
        for ch in chars {
            if inString {
                out.append(ch)
                if escaped { escaped = false } else if ch == "\\" { escaped = true } else if ch == "\"" { inString = false }
                continue
            }
            if ch == "\"" {
                inString = true
                out.append(ch)
                continue
            }
            if ch == "}" || ch == "]" {
                var back = out.count - 1
                while back >= 0 && out[back].isWhitespace { back -= 1 }
                if back >= 0 && out[back] == "," {
                    out.remove(at: back)
                }
            }
            out.append(ch)
        }
        return String(out)
    }

    private static func isIdentStart(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch == "_" || ch == "$")
    }

    private static func isIdentContinue(_ ch: Character) -> Bool {
        ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "$" || ch == "-")
    }
}

enum JSONImport {
    enum SourceFormat: String, Equatable, Sendable {
        case escapedJSON
        case urlParams
        case xml
        case yaml
        case relaxedJSON
    }

    struct Result: Equatable, Sendable {
        let format: SourceFormat
        let json: String
    }

    static func convert(_ text: String, options: JSONFormatOptions = JSONFormatOptions()) -> Result? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if let parsed = try? JSONParser.parse(trimmed) {
            if case .string(let inner) = parsed,
                let nested = try? JSONParser.parse(inner),
                nested.isContainer
            {
                return Result(format: .escapedJSON, json: JSONSerializer.format(nested, options: options))
            }
            return nil
        }

        if let unescaped = try? JSONTool.unescape(trimmed),
            let nested = try? JSONParser.parse(unescaped),
            nested.isContainer
        {
            return Result(format: .escapedJSON, json: JSONSerializer.format(nested, options: options))
        }

        if let params = parseURLParams(trimmed) {
            return Result(format: .urlParams, json: JSONSerializer.format(params, options: options))
        }

        if trimmed.hasPrefix("<"), trimmed.hasSuffix(">"), let xmlValue = XMLToJSONParser.parse(trimmed) {
            return Result(format: .xml, json: JSONSerializer.format(xmlValue, options: options))
        }

        if trimmed.contains("{") || trimmed.contains("["),
            let repaired = JSONRepair.repair(trimmed, options: options)
        {
            return Result(format: .relaxedJSON, json: repaired)
        }

        if let yamlValue = SimpleYAMLParser.parse(trimmed) {
            return Result(format: .yaml, json: JSONSerializer.format(yamlValue, options: options))
        }

        return nil
    }

    private static func parseURLParams(_ text: String) -> JSONDocumentValue? {
        guard !text.contains("\n") else { return nil }
        let queryString: String
        if let components = URLComponents(string: text),
            let scheme = components.scheme?.lowercased(),
            scheme == "http" || scheme == "https",
            let query = components.percentEncodedQuery, !query.isEmpty
        {
            queryString = query
        } else {
            let stripped = text.hasPrefix("?") ? String(text.dropFirst()) : text
            guard stripped.contains("="),
                stripped.contains("&") || stripped.contains("%")
                    || stripped.range(of: #"^[A-Za-z0-9_.\-\[\]]+=[^\s]*$"#, options: .regularExpression) != nil
            else { return nil }
            guard !stripped.contains("{"), !stripped.contains("<") else { return nil }
            queryString = stripped
        }

        var grouped: [String: [JSONDocumentValue]] = [:]
        var order: [String] = []
        for pair in queryString.split(separator: "&", omittingEmptySubsequences: true) {
            let parts = pair.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { return nil }
            let rawKey = String(parts[0]).replacingOccurrences(of: "+", with: " ")
            let rawValue = String(parts[1]).replacingOccurrences(of: "+", with: " ")
            guard let key = rawKey.removingPercentEncoding, !key.isEmpty,
                let decoded = rawValue.removingPercentEncoding
            else { return nil }
            let value: JSONDocumentValue
            if let nested = try? JSONParser.parse(decoded), nested.isContainer {
                value = nested
            } else {
                value = .string(decoded)
            }
            if grouped[key] == nil {
                order.append(key)
                grouped[key] = [value]
            } else {
                grouped[key]?.append(value)
            }
        }
        guard !order.isEmpty else { return nil }
        let members = order.compactMap { key -> JSONObjectMember? in
            guard let values = grouped[key] else { return nil }
            return JSONObjectMember(key: key, value: values.count == 1 ? values[0] : .array(values))
        }
        return .object(members)
    }
}

private final class XMLToJSONParser: NSObject, XMLParserDelegate {
    private final class Element {
        let name: String
        let attributes: [String: String]
        var text = ""
        var children: [Element] = []

        init(name: String, attributes: [String: String]) {
            self.name = name
            self.attributes = attributes
        }

        func toJSON() -> JSONDocumentValue {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if attributes.isEmpty && children.isEmpty {
                return .string(trimmed)
            }
            var members: [JSONObjectMember] = []
            for key in attributes.keys.sorted() {
                members.append(JSONObjectMember(key: "@\(key)", value: .string(attributes[key] ?? "")))
            }
            if !children.isEmpty {
                var grouped: [String: [JSONDocumentValue]] = [:]
                var order: [String] = []
                for child in children {
                    let val = child.toJSON()
                    if grouped[child.name] == nil {
                        order.append(child.name)
                        grouped[child.name] = [val]
                    } else {
                        grouped[child.name]?.append(val)
                    }
                }
                for key in order {
                    if let values = grouped[key] {
                        members.append(
                            JSONObjectMember(key: key, value: values.count == 1 ? values[0] : .array(values)))
                    }
                }
            }
            if !trimmed.isEmpty {
                members.append(JSONObjectMember(key: "#text", value: .string(trimmed)))
            }
            return .object(members)
        }
    }

    private var stack: [Element] = []
    private var root: Element?
    private var failed = false

    static func parse(_ xml: String) -> JSONDocumentValue? {
        let delegate = XMLToJSONParser()
        let parser = XMLParser(data: Data(xml.utf8))
        parser.delegate = delegate
        guard parser.parse(), !delegate.failed, let root = delegate.root else { return nil }
        return .object([JSONObjectMember(key: root.name, value: root.toJSON())])
    }

    func parser(
        _ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?, attributes attributeDict: [String: String]
    ) {
        stack.append(Element(name: elementName, attributes: attributeDict))
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        stack.last?.text.append(string)
    }

    func parser(_ parser: XMLParser, foundCDATA CDATABlock: Data) {
        if let text = String(bytes: CDATABlock, encoding: .utf8) {
            stack.last?.text.append(text)
        }
    }

    func parser(
        _ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        guard let finished = stack.popLast() else { failed = true; return }
        if let parent = stack.last {
            parent.children.append(finished)
        } else {
            root = finished
        }
    }

    func parser(_ parser: XMLParser, parseErrorOccurred parseError: Error) {
        failed = true
    }
}

private enum SimpleYAMLParser {
    private struct Line {
        let indent: Int
        let content: String
    }

    static func parse(_ text: String) -> JSONDocumentValue? {
        let rawLines = text.components(separatedBy: .newlines)
        var lines: [Line] = []
        var sawYAMLStructure = false

        for raw in rawLines {
            let cleaned = stripInlineComment(raw)
            let trimmed = cleaned.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed == "---" || trimmed == "..." { continue }
            let indent = cleaned.prefix(while: { $0 == " " }).count
            if trimmed.hasPrefix("- ") || trimmed == "-" || splitKeyValue(trimmed) != nil {
                sawYAMLStructure = true
            }
            lines.append(Line(indent: indent, content: trimmed))
        }
        guard sawYAMLStructure, !lines.isEmpty else { return nil }
        var index = 0
        guard let value = parseBlock(lines, index: &index, minIndent: lines[0].indent),
            index == lines.count
        else { return nil }
        return value.isContainer ? value : nil
    }

    private static func parseBlock(_ lines: [Line], index: inout Int, minIndent: Int) -> JSONDocumentValue? {
        guard index < lines.count else { return nil }
        if lines[index].content.hasPrefix("- ") || lines[index].content == "-" {
            return parseSequence(lines, index: &index, indent: lines[index].indent)
        }
        if splitKeyValue(lines[index].content) != nil {
            return parseMapping(lines, index: &index, indent: lines[index].indent)
        }
        let scalar = parseScalar(lines[index].content)
        index += 1
        return scalar
    }

    private static func parseSequence(_ lines: [Line], index: inout Int, indent: Int) -> JSONDocumentValue? {
        var items: [JSONDocumentValue] = []
        while index < lines.count && lines[index].indent == indent {
            let content = lines[index].content
            guard content.hasPrefix("- ") || content == "-" else { break }
            let rest = content == "-" ? "" : String(content.dropFirst(2)).trimmingCharacters(in: .whitespaces)
            index += 1
            if rest.isEmpty {
                if index < lines.count && lines[index].indent > indent {
                    if let nested = parseBlock(lines, index: &index, minIndent: lines[index].indent) {
                        items.append(nested)
                    }
                } else {
                    items.append(.null)
                }
            } else if let (k, v) = splitKeyValue(rest) {
                var members: [JSONObjectMember] = []
                if let inlineVal = v {
                    members.append(JSONObjectMember(key: k, value: parseScalar(inlineVal)))
                } else if index < lines.count && lines[index].indent > indent {
                    let nested = parseBlock(lines, index: &index, minIndent: lines[index].indent) ?? .null
                    members.append(JSONObjectMember(key: k, value: nested))
                } else {
                    members.append(JSONObjectMember(key: k, value: .null))
                }
                if index < lines.count && lines[index].indent > indent,
                    case .object(let more)? = parseMapping(lines, index: &index, indent: lines[index].indent)
                {
                    members.append(contentsOf: more)
                }
                items.append(.object(members))
            } else {
                items.append(parseScalar(rest))
            }
        }
        return .array(items)
    }

    private static func parseMapping(_ lines: [Line], index: inout Int, indent: Int) -> JSONDocumentValue? {
        var members: [JSONObjectMember] = []
        while index < lines.count && lines[index].indent == indent {
            guard let (key, valuePart) = splitKeyValue(lines[index].content) else { break }
            index += 1
            if let valuePart {
                members.append(JSONObjectMember(key: key, value: parseScalar(valuePart)))
            } else if index < lines.count && lines[index].indent > indent {
                let nested = parseBlock(lines, index: &index, minIndent: lines[index].indent) ?? .null
                members.append(JSONObjectMember(key: key, value: nested))
            } else if index < lines.count && lines[index].indent == indent,
                lines[index].content.hasPrefix("- ")
            {
                let nested = parseSequence(lines, index: &index, indent: indent) ?? .array([])
                members.append(JSONObjectMember(key: key, value: nested))
            } else {
                members.append(JSONObjectMember(key: key, value: .null))
            }
        }
        return members.isEmpty ? nil : .object(members)
    }

    private static func splitKeyValue(_ line: String) -> (String, String?)? {
        guard !line.hasPrefix("- ") else { return nil }
        var inSingle = false
        var inDouble = false
        var escaped = false
        var idx = line.startIndex
        while idx < line.endIndex {
            let ch = line[idx]
            if escaped { escaped = false; idx = line.index(after: idx); continue }
            if inDouble {
                if ch == "\\" { escaped = true } else if ch == "\"" { inDouble = false }
            } else if inSingle {
                if ch == "'" { inSingle = false }
            } else if ch == "\"" {
                inDouble = true
            } else if ch == "'" {
                inSingle = true
            } else if ch == ":" {
                let after = line.index(after: idx)
                guard after == line.endIndex || line[after].isWhitespace else {
                    idx = after
                    continue
                }
                let rawKey = line[..<idx].trimmingCharacters(in: .whitespaces)
                let key = unquote(rawKey)
                guard !key.isEmpty else { return nil }
                let rest = line[after...].trimmingCharacters(in: .whitespaces)
                return (key, rest.isEmpty ? nil : rest)
            }
            idx = line.index(after: idx)
        }
        return nil
    }

    private static func parseScalar(_ text: String) -> JSONDocumentValue {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("\"") || trimmed.hasPrefix("'") {
            return .string(unquote(trimmed))
        }
        switch trimmed.lowercased() {
        case "null", "~": return .null
        case "true": return .bool(true)
        case "false": return .bool(false)
        default:
            if (try? JSONParser.parse(trimmed)).flatMap({
                if case .number = $0 { return $0 }
                return nil
            }) != nil {
                return .number(trimmed)
            }
            return .string(trimmed)
        }
    }

    private static func unquote(_ text: String) -> String {
        guard text.count >= 2 else { return text }
        if text.hasPrefix("\""), text.hasSuffix("\""),
            case .string(let value)? = try? JSONParser.parse(text)
        {
            return value
        }
        if text.hasPrefix("'"), text.hasSuffix("'") {
            return String(text.dropFirst().dropLast()).replacingOccurrences(of: "''", with: "'")
        }
        return text
    }

    private static func stripInlineComment(_ line: String) -> String {
        var inSingle = false
        var inDouble = false
        var escaped = false
        var prevSpace = true
        var idx = line.startIndex
        while idx < line.endIndex {
            let ch = line[idx]
            if escaped { escaped = false; prevSpace = false; idx = line.index(after: idx); continue }
            if inDouble {
                if ch == "\\" { escaped = true } else if ch == "\"" { inDouble = false }
            } else if inSingle {
                if ch == "'" { inSingle = false }
            } else if ch == "\"" {
                inDouble = true
            } else if ch == "'" {
                inSingle = true
            } else if ch == "#" && prevSpace {
                return String(line[..<idx])
            }
            prevSpace = ch.isWhitespace
            idx = line.index(after: idx)
        }
        return line
    }
}

struct JSONDocumentStats: Equatable, Sendable {
    enum RootKind: Equatable, Sendable {
        case object(Int)
        case array(Int)
        case string
        case number
        case bool
        case null
    }

    let bytes: Int
    let lines: Int
    let keyCount: Int
    let maxDepth: Int
    let rootKind: RootKind?

    static func compute(text: String, value: JSONDocumentValue?) -> JSONDocumentStats {
        let bytes = text.utf8.count
        let lines = JSONTool.logicalLineCount(text)
        guard let value else {
            return JSONDocumentStats(bytes: bytes, lines: lines, keyCount: 0, maxDepth: 0, rootKind: nil)
        }
        var keys = 0
        var maxDepth = 0
        walk(value, depth: 1, keys: &keys, maxDepth: &maxDepth)
        let rootKind: RootKind
        switch value {
        case .object(let members): rootKind = .object(members.count)
        case .array(let elements): rootKind = .array(elements.count)
        case .string: rootKind = .string
        case .number: rootKind = .number
        case .bool: rootKind = .bool
        case .null: rootKind = .null
        }
        return JSONDocumentStats(
            bytes: bytes, lines: lines, keyCount: keys, maxDepth: maxDepth, rootKind: rootKind)
    }

    private static func walk(_ value: JSONDocumentValue, depth: Int, keys: inout Int, maxDepth: inout Int) {
        maxDepth = max(maxDepth, depth)
        switch value {
        case .object(let members):
            keys += members.count
            for member in members {
                walk(member.value, depth: depth + 1, keys: &keys, maxDepth: &maxDepth)
            }
        case .array(let elements):
            for element in elements {
                walk(element, depth: depth + 1, keys: &keys, maxDepth: &maxDepth)
            }
        default:
            break
        }
    }
}

struct JSONValueTreeNode: Identifiable, Equatable, Sendable {
    let id: String
    let key: String?
    let index: Int?
    let value: JSONDocumentValue
    let jsonPath: String
    let jsPath: String
    let depth: Int
    let childCount: Int
    let children: [JSONValueTreeNode]

    var isContainer: Bool { value.isContainer }

    static func build(from value: JSONDocumentValue, sortKeys: Bool = false) -> JSONValueTreeNode {
        buildNode(key: nil, index: nil, value: value, jsonPath: "$", jsPath: "this", depth: 0, sortKeys: sortKeys)
    }

    private static func buildNode(
        key: String?,
        index: Int?,
        value: JSONDocumentValue,
        jsonPath: String,
        jsPath: String,
        depth: Int,
        sortKeys: Bool
    ) -> JSONValueTreeNode {
        switch value {
        case .object(let members):
            let ordered = sortKeys ? members.sorted { $0.key < $1.key } : members
            let children = ordered.map { member in
                let segment = pathSegment(for: member.key)
                return buildNode(
                    key: member.key,
                    index: nil,
                    value: member.value,
                    jsonPath: jsonPath + segment,
                    jsPath: jsPath + segment,
                    depth: depth + 1,
                    sortKeys: sortKeys)
            }
            return JSONValueTreeNode(
                id: jsonPath, key: key, index: index, value: value,
                jsonPath: jsonPath, jsPath: jsPath, depth: depth,
                childCount: children.count, children: children)
        case .array(let elements):
            let children = elements.enumerated().map { offset, element in
                buildNode(
                    key: nil,
                    index: offset,
                    value: element,
                    jsonPath: "\(jsonPath)[\(offset)]",
                    jsPath: "\(jsPath)[\(offset)]",
                    depth: depth + 1,
                    sortKeys: sortKeys)
            }
            return JSONValueTreeNode(
                id: jsonPath, key: key, index: index, value: value,
                jsonPath: jsonPath, jsPath: jsPath, depth: depth,
                childCount: children.count, children: children)
        default:
            return JSONValueTreeNode(
                id: jsonPath, key: key, index: index, value: value,
                jsonPath: jsonPath, jsPath: jsPath, depth: depth,
                childCount: 0, children: [])
        }
    }

    static func pathSegment(for key: String) -> String {
        if let first = key.first, first.isASCII, first.isLetter || first == "_" || first == "$",
            key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "$") })
        {
            return ".\(key)"
        }
        return "[\(JSONSerializer.escapeString(key))]"
    }

    func collectExpandableIDs(maxDepth: Int? = nil) -> Set<String> {
        var ids: Set<String> = []
        gatherExpandable(self, maxDepth: maxDepth, into: &ids)
        return ids
    }

    private func gatherExpandable(_ node: JSONValueTreeNode, maxDepth: Int?, into ids: inout Set<String>) {
        guard node.isContainer else { return }
        if let maxDepth, node.depth >= maxDepth { return }
        ids.insert(node.id)
        for child in node.children {
            gatherExpandable(child, maxDepth: maxDepth, into: &ids)
        }
    }

    func flattened(expandedIDs: Set<String>, matching query: String? = nil) -> [JSONValueTreeNode] {
        let needle = query?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        var result: [JSONValueTreeNode] = []
        if needle.isEmpty {
            flattenVisible(self, expandedIDs: expandedIDs, into: &result)
        } else {
            _ = flattenMatching(self, query: needle, into: &result)
        }
        return result
    }

    private func flattenVisible(
        _ node: JSONValueTreeNode, expandedIDs: Set<String>, into out: inout [JSONValueTreeNode]
    ) {
        out.append(node)
        guard node.isContainer, expandedIDs.contains(node.id) else { return }
        for child in node.children {
            flattenVisible(child, expandedIDs: expandedIDs, into: &out)
        }
    }

    private func flattenMatching(
        _ node: JSONValueTreeNode, query: String, into out: inout [JSONValueTreeNode]
    ) -> Bool {
        let keyMatches = node.key?.lowercased().contains(query) ?? false
        let scalarMatches = scalarText(node.value)?.lowercased().contains(query) ?? false
        let selfMatches = keyMatches || scalarMatches
        let insertIndex = out.count
        var childMatches = false
        var subtree: [JSONValueTreeNode] = []
        for child in node.children where flattenMatching(child, query: query, into: &subtree) {
            childMatches = true
        }
        guard selfMatches || childMatches else { return false }
        out.insert(node, at: insertIndex)
        out.append(contentsOf: subtree)
        return true
    }

    private func scalarText(_ value: JSONDocumentValue) -> String? {
        switch value {
        case .string(let s): return s
        case .number(let n): return n
        case .bool(let b): return b ? "true" : "false"
        case .null: return "null"
        case .object, .array: return nil
        }
    }
}
