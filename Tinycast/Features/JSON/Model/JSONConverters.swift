import Foundation

enum JSONExportFormat: String, CaseIterable, Identifiable, Sendable {
    case typeScript
    case swiftCodable
    case yaml
    case xml
    case urlQuery

    var id: String { rawValue }
}

enum JSONConverters {
    static func convert(_ value: JSONDocumentValue, to format: JSONExportFormat) -> String {
        switch format {
        case .typeScript: return toTypeScript(value)
        case .swiftCodable: return toSwiftCodable(value)
        case .yaml: return toYAML(value)
        case .xml: return toXML(value)
        case .urlQuery: return toURLQuery(value)
        }
    }

    // MARK: - TypeScript

    static func toTypeScript(_ value: JSONDocumentValue, rootName: String = "Root") -> String {
        var declarations: [String] = []
        var usedNames: Set<String> = []
        let rootType = tsType(
            for: value, key: rootName, isRoot: true,
            usedNames: &usedNames, declarations: &declarations)
        if case .object = value {
            return declarations.joined(separator: "\n\n")
        }
        let header = "export type \(rootName) = \(rootType);"
        if declarations.isEmpty { return header }
        return ([header] + declarations).joined(separator: "\n\n")
    }

    private static func tsType(
        for value: JSONDocumentValue,
        key: String,
        isRoot: Bool,
        usedNames: inout Set<String>,
        declarations: inout [String]
    ) -> String {
        switch value {
        case .object(let members):
            let name = uniqueTypeName(key, usedNames: &usedNames)
            let body = tsInterface(name: name, members: members, usedNames: &usedNames, declarations: &declarations)
            declarations.append(body)
            return name
        case .array(let elements):
            guard !elements.isEmpty else { return "unknown[]" }
            let elemKey = isRoot ? "\(key)Item" : singularize(key)
            let merged = mergeArrayType(
                elements, elemKey: elemKey, usedNames: &usedNames, declarations: &declarations)
            return merged.contains(" ") ? "(\(merged))[]" : "\(merged)[]"
        case .string: return "string"
        case .number: return "number"
        case .bool: return "boolean"
        case .null: return "null"
        }
    }

    private static func mergeArrayType(
        _ elements: [JSONDocumentValue],
        elemKey: String,
        usedNames: inout Set<String>,
        declarations: inout [String]
    ) -> String {
        var objectArrays: [[JSONObjectMember]] = []
        var otherTypes: [String] = []
        for element in elements {
            if case .object(let members) = element {
                objectArrays.append(members)
            } else {
                let type = tsType(
                    for: element, key: elemKey, isRoot: false,
                    usedNames: &usedNames, declarations: &declarations)
                if !otherTypes.contains(type) { otherTypes.append(type) }
            }
        }
        if !objectArrays.isEmpty {
            let name = uniqueTypeName(elemKey, usedNames: &usedNames)
            let decl = tsMergedInterface(
                name: name, objects: objectArrays, usedNames: &usedNames, declarations: &declarations)
            declarations.append(decl)
            otherTypes.insert(name, at: 0)
        }
        return otherTypes.joined(separator: " | ")
    }

    private static func tsInterface(
        name: String,
        members: [JSONObjectMember],
        usedNames: inout Set<String>,
        declarations: inout [String]
    ) -> String {
        var lines = ["export interface \(name) {"]
        for member in members {
            let field = tsFieldName(member.key)
            let isNull = member.value == .null
            let type = isNull
                ? "unknown"
                : tsType(
                    for: member.value, key: member.key, isRoot: false,
                    usedNames: &usedNames, declarations: &declarations)
            lines.append("  \(field)\(isNull ? "?" : ""): \(type);")
        }
        lines.append("}")
        return lines.joined(separator: "\n")
    }

    private static func tsMergedInterface(
        name: String,
        objects: [[JSONObjectMember]],
        usedNames: inout Set<String>,
        declarations: inout [String]
    ) -> String {
        var order: [String] = []
        var valuesByKey: [String: [JSONDocumentValue]] = [:]
        var presentCount: [String: Int] = [:]

        for members in objects {
            var seen: Set<String> = []
            for member in members {
                if valuesByKey[member.key] == nil {
                    order.append(member.key)
                    valuesByKey[member.key] = []
                }
                valuesByKey[member.key]?.append(member.value)
                if seen.insert(member.key).inserted {
                    presentCount[member.key, default: 0] += 1
                }
            }
        }

        var lines = ["export interface \(name) {"]
        for key in order {
            let values = valuesByKey[key] ?? []
            let nonNullValues = values.filter { $0 != .null }
            let isOptional = (presentCount[key] ?? 0) < objects.count || nonNullValues.count < values.count
            let type: String
            if nonNullValues.isEmpty {
                type = "unknown"
            } else {
                var types: [String] = []
                var nestedObjects: [[JSONObjectMember]] = []
                for val in nonNullValues {
                    if case .object(let members) = val {
                        nestedObjects.append(members)
                    } else {
                        let t = tsType(
                            for: val, key: key, isRoot: false,
                            usedNames: &usedNames, declarations: &declarations)
                        if !types.contains(t) { types.append(t) }
                    }
                }
                if !nestedObjects.isEmpty {
                    let subName = uniqueTypeName(key, usedNames: &usedNames)
                    declarations.append(
                        tsMergedInterface(
                            name: subName, objects: nestedObjects,
                            usedNames: &usedNames, declarations: &declarations))
                    types.insert(subName, at: 0)
                }
                type = types.joined(separator: " | ")
            }
            lines.append("  \(tsFieldName(key))\(isOptional ? "?" : ""): \(type);")
        }
        lines.append("}")
        return lines.joined(separator: "\n")
    }

    private static func tsFieldName(_ key: String) -> String {
        if key.isEmpty { return "''" }
        if let first = key.first, first.isASCII, first.isLetter || first == "_" || first == "$",
            key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "$") })
        {
            return key
        }
        return JSONSerializer.escapeString(key)
    }

    // MARK: - Swift Codable

    static func toSwiftCodable(_ value: JSONDocumentValue, rootName: String = "Root") -> String {
        var declarations: [String] = []
        var usedNames: Set<String> = []
        let rootType = swiftType(
            for: value, key: rootName, isRoot: true,
            usedNames: &usedNames, declarations: &declarations)
        if case .object = value {
            return declarations.joined(separator: "\n\n")
        }
        let alias = "typealias \(rootName) = \(rootType)"
        if declarations.isEmpty { return alias }
        return ([alias] + declarations).joined(separator: "\n\n")
    }

    private static func swiftType(
        for value: JSONDocumentValue,
        key: String,
        isRoot: Bool,
        usedNames: inout Set<String>,
        declarations: inout [String]
    ) -> String {
        switch value {
        case .object(let members):
            let name = uniqueTypeName(key, usedNames: &usedNames)
            declarations.append(
                swiftStruct(name: name, members: members, usedNames: &usedNames, declarations: &declarations))
            return name
        case .array(let elements):
            guard !elements.isEmpty else { return "[String]" }
            let elemKey = isRoot ? "\(key)Item" : singularize(key)
            let objects = elements.compactMap(\.objectMembers)
            if objects.count == elements.count {
                let name = uniqueTypeName(elemKey, usedNames: &usedNames)
                declarations.append(
                    swiftMergedStruct(
                        name: name, objects: objects, usedNames: &usedNames, declarations: &declarations))
                return "[\(name)]"
            }
            let nonNull = elements.filter { $0 != .null }
            guard let sample = nonNull.first else { return "[String?]" }
            let inner = swiftType(
                for: sample, key: elemKey, isRoot: false,
                usedNames: &usedNames, declarations: &declarations)
            return nonNull.count < elements.count ? "[\(inner)?]" : "[\(inner)]"
        case .string: return "String"
        case .number(let lexeme): return swiftNumberType(for: [lexeme])
        case .bool: return "Bool"
        case .null: return "String?"
        }
    }

    private static func swiftStruct(
        name: String,
        members: [JSONObjectMember],
        usedNames: inout Set<String>,
        declarations: inout [String]
    ) -> String {
        var props: [String] = []
        var codingKeys: [(prop: String, raw: String)] = []
        var usedProps: Set<String> = []
        var needsCodingKeys = false

        for member in members {
            let propName = swiftPropertyName(for: member.key, used: &usedProps)
            if propName != member.key { needsCodingKeys = true }
            codingKeys.append((propName, member.key))
            let type: String
            if member.value == .null {
                type = "String?"
            } else if case .number(let lexeme) = member.value {
                type = swiftNumberType(for: [lexeme])
            } else {
                type = swiftType(
                    for: member.value, key: member.key, isRoot: false,
                    usedNames: &usedNames, declarations: &declarations)
            }
            props.append("    let \(escapeSwiftKeyword(propName)): \(type)")
        }

        return renderSwiftStruct(name: name, props: props, codingKeys: needsCodingKeys ? codingKeys : nil)
    }

    private static func swiftMergedStruct(
        name: String,
        objects: [[JSONObjectMember]],
        usedNames: inout Set<String>,
        declarations: inout [String]
    ) -> String {
        var order: [String] = []
        var valuesByKey: [String: [JSONDocumentValue]] = [:]
        var presentCount: [String: Int] = [:]

        for members in objects {
            var seen: Set<String> = []
            for member in members {
                if valuesByKey[member.key] == nil {
                    order.append(member.key)
                    valuesByKey[member.key] = []
                }
                valuesByKey[member.key]?.append(member.value)
                if seen.insert(member.key).inserted {
                    presentCount[member.key, default: 0] += 1
                }
            }
        }

        var props: [String] = []
        var codingKeys: [(prop: String, raw: String)] = []
        var usedProps: Set<String> = []
        var needsCodingKeys = false

        for key in order {
            let propName = swiftPropertyName(for: key, used: &usedProps)
            if propName != key { needsCodingKeys = true }
            codingKeys.append((propName, key))
            let values = valuesByKey[key] ?? []
            let nonNull = values.filter { $0 != .null }
            let optional = (presentCount[key] ?? 0) < objects.count || nonNull.count < values.count
            let baseType: String
            if nonNull.isEmpty {
                baseType = "String"
            } else if nonNull.allSatisfy({
                if case .number = $0 { return true }
                return false
            }) {
                let lexemes = nonNull.compactMap { value -> String? in
                    if case .number(let s) = value { return s }
                    return nil
                }
                baseType = swiftNumberType(for: lexemes)
            } else if let first = nonNull.first {
                let objectsOnly = nonNull.compactMap(\.objectMembers)
                if objectsOnly.count == nonNull.count {
                    let subName = uniqueTypeName(key, usedNames: &usedNames)
                    declarations.append(
                        swiftMergedStruct(
                            name: subName, objects: objectsOnly,
                            usedNames: &usedNames, declarations: &declarations))
                    baseType = subName
                } else {
                    baseType = swiftType(
                        for: first, key: key, isRoot: false,
                        usedNames: &usedNames, declarations: &declarations)
                }
            } else {
                baseType = "String"
            }
            let finalType = optional && !baseType.hasSuffix("?") ? "\(baseType)?" : baseType
            props.append("    let \(escapeSwiftKeyword(propName)): \(finalType)")
        }

        return renderSwiftStruct(name: name, props: props, codingKeys: needsCodingKeys ? codingKeys : nil)
    }

    private static func renderSwiftStruct(
        name: String, props: [String], codingKeys: [(prop: String, raw: String)]?
    ) -> String {
        var lines = ["struct \(name): Codable, Sendable {"]
        lines.append(contentsOf: props)
        if let codingKeys, !codingKeys.isEmpty {
            lines.append("")
            lines.append("    enum CodingKeys: String, CodingKey {")
            for entry in codingKeys {
                if entry.prop == entry.raw {
                    lines.append("        case \(escapeSwiftKeyword(entry.prop))")
                } else {
                    lines.append(
                        "        case \(escapeSwiftKeyword(entry.prop)) = \(JSONSerializer.escapeString(entry.raw))")
                }
            }
            lines.append("    }")
        }
        lines.append("}")
        return lines.joined(separator: "\n")
    }

    private static func swiftNumberType(for lexemes: [String]) -> String {
        if lexemes.contains(where: { $0.contains(".") || $0.contains("e") || $0.contains("E") }) {
            return "Double"
        }
        if lexemes.contains(where: { Int($0) == nil }) {
            return "Int64"
        }
        return "Int"
    }

    private static func swiftPropertyName(for raw: String, used: inout Set<String>) -> String {
        let parts = raw
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map(String.init)
        var base: String
        if let first = parts.first {
            let head = first.prefix(1).lowercased() + first.dropFirst()
            let tail = parts.dropFirst().map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined()
            base = head + tail
        } else {
            base = "field"
        }
        if let first = base.first, first.isNumber { base = "field\(base)" }
        if base.isEmpty { base = "field" }
        var candidate = base
        var suffix = 2
        while used.contains(candidate) {
            candidate = "\(base)\(suffix)"
            suffix += 1
        }
        used.insert(candidate)
        return candidate
    }

    private static let swiftKeywords: Set<String> = [
        "associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func",
        "import", "init", "inout", "internal", "let", "open", "operator", "private",
        "protocol", "public", "static", "struct", "subscript", "typealias", "var",
        "break", "case", "continue", "default", "defer", "do", "else", "fallthrough",
        "for", "guard", "if", "in", "repeat", "return", "switch", "where", "while",
        "as", "catch", "false", "is", "nil", "rethrows", "super", "self", "Self",
        "throw", "throws", "true", "try",
    ]

    private static func escapeSwiftKeyword(_ name: String) -> String {
        swiftKeywords.contains(name) ? "`\(name)`" : name
    }

    // MARK: - YAML

    static func toYAML(_ value: JSONDocumentValue) -> String {
        var lines: [String] = []
        writeYAML(value, indent: 0, lines: &lines)
        return lines.joined(separator: "\n")
    }

    private static func writeYAML(_ value: JSONDocumentValue, indent: Int, lines: inout [String]) {
        let pad = String(repeating: "  ", count: indent)
        switch value {
        case .object(let members):
            if members.isEmpty {
                lines.append("\(pad){}")
                return
            }
            for member in members {
                let key = yamlKey(member.key)
                if member.value.isContainer && !isEmptyContainer(member.value) {
                    lines.append("\(pad)\(key):")
                    writeYAML(member.value, indent: indent + 1, lines: &lines)
                } else {
                    lines.append("\(pad)\(key): \(yamlScalar(member.value))")
                }
            }
        case .array(let elements):
            if elements.isEmpty {
                lines.append("\(pad)[]")
                return
            }
            for element in elements {
                if case .object(let members) = element, !members.isEmpty {
                    let first = members[0]
                    let key = yamlKey(first.key)
                    if first.value.isContainer && !isEmptyContainer(first.value) {
                        lines.append("\(pad)- \(key):")
                        writeYAML(first.value, indent: indent + 2, lines: &lines)
                    } else {
                        lines.append("\(pad)- \(key): \(yamlScalar(first.value))")
                    }
                    if members.count > 1 {
                        writeYAML(.object(Array(members.dropFirst())), indent: indent + 1, lines: &lines)
                    }
                } else if element.isContainer && !isEmptyContainer(element) {
                    lines.append("\(pad)-")
                    writeYAML(element, indent: indent + 1, lines: &lines)
                } else {
                    lines.append("\(pad)- \(yamlScalar(element))")
                }
            }
        default:
            lines.append("\(pad)\(yamlScalar(value))")
        }
    }

    private static func isEmptyContainer(_ value: JSONDocumentValue) -> Bool {
        switch value {
        case .object(let m): return m.isEmpty
        case .array(let e): return e.isEmpty
        default: return false
        }
    }

    private static func yamlKey(_ key: String) -> String {
        if key.isEmpty || needsYAMLQuotes(key) {
            return JSONSerializer.escapeString(key)
        }
        return key
    }

    private static func yamlScalar(_ value: JSONDocumentValue) -> String {
        switch value {
        case .null: return "null"
        case .bool(let flag): return flag ? "true" : "false"
        case .number(let lexeme): return lexeme
        case .object: return "{}"
        case .array: return "[]"
        case .string(let text):
            return needsYAMLQuotes(text) ? JSONSerializer.escapeString(text) : text
        }
    }

    private static let yamlReserved: Set<String> = [
        "true", "false", "null", "yes", "no", "on", "off", "~",
    ]

    private static func needsYAMLQuotes(_ text: String) -> Bool {
        if text.isEmpty { return true }
        if text != text.trimmingCharacters(in: .whitespacesAndNewlines) { return true }
        if yamlReserved.contains(text.lowercased()) { return true }
        if text.contains("\n") || text.contains("\r") || text.contains(": ") || text.contains(" #") {
            return true
        }
        if let first = text.first, "-?:,[]{}#&*!|>\"'%@`".contains(first) {
            return true
        }
        if Double(text) != nil { return true }
        return false
    }

    // MARK: - XML

    static func toXML(_ value: JSONDocumentValue, pretty: Bool = true) -> String {
        switch value {
        case .object(let members):
            if members.count == 1, let only = members.first, only.value.arrayElements == nil {
                return xmlNode(key: only.key, value: only.value, depth: 0, pretty: pretty)
            }
            let inner = members.map { xmlNode(key: $0.key, value: $0.value, depth: 1, pretty: pretty) }
            if pretty {
                return "<root>\n\(inner.joined(separator: "\n"))\n</root>"
            }
            return "<root>\(inner.joined())</root>"
        case .array(let elements):
            let inner = elements.map { xmlNode(key: "element", value: $0, depth: 1, pretty: pretty) }
            if pretty {
                return "<root>\n\(inner.joined(separator: "\n"))\n</root>"
            }
            return "<root>\(inner.joined())</root>"
        default:
            return "<root>\(xmlEscape(scalarString(value)))</root>"
        }
    }

    private static func xmlNode(key: String, value: JSONDocumentValue, depth: Int, pretty: Bool) -> String {
        let tag = sanitizeXMLName(key)
        let pad = pretty ? String(repeating: "  ", count: depth) : ""
        if case .array(let elements) = value {
            return elements.map { xmlNode(key: key, value: $0, depth: depth, pretty: pretty) }
                .joined(separator: pretty ? "\n" : "")
        }
        if case .object(let members) = value {
            var attrs = ""
            var children: [JSONObjectMember] = []
            for member in members {
                if member.key.hasPrefix("@") {
                    let name = sanitizeXMLName(String(member.key.dropFirst()))
                    attrs += " \(name)=\"\(xmlEscape(scalarString(member.value)))\""
                } else {
                    children.append(member)
                }
            }
            guard !children.isEmpty else { return "\(pad)<\(tag)\(attrs)/>" }
            let onlyText = children.count == 1 && children[0].key == "#text"
            if onlyText {
                return "\(pad)<\(tag)\(attrs)>\(xmlEscape(scalarString(children[0].value)))</\(tag)>"
            }
            var innerParts: [String] = []
            for child in children {
                if child.key == "#text" {
                    innerParts.append(xmlEscape(scalarString(child.value)))
                } else if child.key == "#cdata" {
                    innerParts.append("<![CDATA[\(scalarString(child.value))]]>")
                } else {
                    innerParts.append(xmlNode(key: child.key, value: child.value, depth: depth + 1, pretty: pretty))
                }
            }
            if pretty {
                return "\(pad)<\(tag)\(attrs)>\n\(innerParts.joined(separator: "\n"))\n\(pad)</\(tag)>"
            }
            return "<\(tag)\(attrs)>\(innerParts.joined())</\(tag)>"
        }
        return "\(pad)<\(tag)>\(xmlEscape(scalarString(value)))</\(tag)>"
    }

    private static func xmlEscape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func sanitizeXMLName(_ raw: String) -> String {
        let cleaned = raw.replacingOccurrences(of: "/", with: "-")
            .filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" || $0 == "." || $0 == ":" }
        guard let first = cleaned.first, first.isLetter || first == "_" else {
            return "item"
        }
        return cleaned
    }

    // MARK: - URL Query

    static func toURLQuery(_ value: JSONDocumentValue) -> String {
        guard case .object(let members) = value else {
            return urlEncode(scalarOrCompact(value))
        }
        var pairs: [String] = []
        for member in members {
            let key = urlEncode(member.key)
            if case .array(let elements) = member.value {
                for element in elements {
                    pairs.append("\(key)=\(urlEncode(scalarOrCompact(element)))")
                }
            } else {
                pairs.append("\(key)=\(urlEncode(scalarOrCompact(member.value)))")
            }
        }
        return pairs.joined(separator: "&")
    }

    private static func scalarOrCompact(_ value: JSONDocumentValue) -> String {
        value.isContainer ? JSONSerializer.compact(value) : scalarString(value)
    }

    private static func urlEncode(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&+=?#")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func scalarString(_ value: JSONDocumentValue) -> String {
        switch value {
        case .null: return ""
        case .bool(let flag): return flag ? "true" : "false"
        case .number(let lexeme): return lexeme
        case .string(let text): return text
        case .object, .array: return JSONSerializer.compact(value)
        }
    }

    // MARK: - Naming

    private static func uniqueTypeName(_ key: String, usedNames: inout Set<String>) -> String {
        var base = pascalCase(key)
        if base.isEmpty { base = "Root" }
        if let first = base.first, first.isNumber { base = "Item\(base)" }
        if usedNames.insert(base).inserted { return base }
        var index = 2
        while !usedNames.insert("\(base)\(index)").inserted { index += 1 }
        return "\(base)\(index)"
    }

    private static func pascalCase(_ key: String) -> String {
        key.split(whereSeparator: { !$0.isLetter && !$0.isNumber })
            .map { $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined()
    }

    private static func singularize(_ key: String) -> String {
        if key.hasSuffix("ies") && key.count > 3 { return String(key.dropLast(3)) + "y" }
        if key.hasSuffix("s") && !key.hasSuffix("ss") && key.count > 1 { return String(key.dropLast()) }
        return key
    }
}
