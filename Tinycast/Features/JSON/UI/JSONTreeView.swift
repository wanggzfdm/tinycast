import SwiftUI

struct JSONTreeView: View {
    let root: JSONValueTreeNode?
    let searchQuery: String
    let canRepair: Bool
    let onCopy: (String, String) -> Void
    let onRepair: () -> Void

    @State private var expandedIDs: Set<String> = ["$"]
    @State private var selectedID: String?
    @State private var seededRootID: String?

    private var visibleNodes: [JSONValueTreeNode] {
        guard let root else { return [] }
        return root.flattened(expandedIDs: expandedIDs, matching: searchQuery)
    }

    private var selectedNode: JSONValueTreeNode? {
        guard let selectedID else { return root }
        return visibleNodes.first { $0.id == selectedID } ?? root
    }

    var body: some View {
        VStack(spacing: 0) {
            if let root {
                treeHeader(root: root)
                Divider().overlay(Theme.Colors.separator)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 1) {
                        ForEach(visibleNodes) { node in
                            JSONTreeRow(
                                node: node,
                                isExpanded: expandedIDs.contains(node.id)
                                    || !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                                isSelected: selectedID == node.id,
                                onToggle: { toggle(node) },
                                onSelect: { selectedID = node.id },
                                onDoubleTap: { handleDoubleTap(node) },
                                onCopyPath: { onCopy(node.jsonPath, String(localized: "Copied JSONPath")) },
                                onCopyValue: { copyValue(of: node) },
                                onCopyKey: node.key.map { key in
                                    { onCopy(key, String(localized: "Copied key")) }
                                })
                        }
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                }
            } else {
                emptyState
            }
        }
        .onAppear { seedExpansion() }
        .onChange(of: root) { _, _ in seedExpansion() }
    }

    private func treeHeader(root: JSONValueTreeNode) -> some View {
        HStack(spacing: 8) {
            Button {
                expandedIDs = root.collectExpandableIDs()
            } label: {
                Label("Expand All", systemImage: "chevron.down.square")
                    .font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Button {
                expandedIDs = root.collectExpandableIDs(maxDepth: 1)
            } label: {
                Label("Collapse", systemImage: "chevron.right.square")
                    .font(.system(size: 11))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)

            Divider().frame(height: 14)

            if let path = selectedNode?.jsonPath {
                Text(verbatim: path)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 4)
                Button {
                    onCopy(path, String(localized: "Copied JSONPath"))
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help(String(localized: "Copy Path"))
                .accessibilityLabel(String(localized: "Copy Path"))
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Theme.Colors.controlSurface.opacity(0.45))
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("Invalid JSON", systemImage: "curlybraces")
        } description: {
            Text("Fix syntax errors to browse the JSON tree.")
        } actions: {
            if canRepair {
                Button("Repair JSON", action: onRepair)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func seedExpansion() {
        guard let root else { return }
        if seededRootID == nil || !expandedIDs.contains("$") {
            expandedIDs = root.collectExpandableIDs(maxDepth: 2)
            seededRootID = root.id
        }
    }

    private func toggle(_ node: JSONValueTreeNode) {
        guard node.isContainer else { return }
        if expandedIDs.contains(node.id) {
            expandedIDs.remove(node.id)
        } else {
            expandedIDs.insert(node.id)
        }
    }

    private func handleDoubleTap(_ node: JSONValueTreeNode) {
        if node.isContainer {
            toggle(node)
        } else {
            copyValue(of: node)
        }
    }

    private func copyValue(of node: JSONValueTreeNode) {
        let text: String
        switch node.value {
        case .string(let s): text = s
        case .number(let n): text = n
        case .bool(let b): text = b ? "true" : "false"
        case .null: text = "null"
        case .object, .array: text = JSONSerializer.format(node.value)
        }
        onCopy(text, String(localized: "Copied value"))
    }
}

private struct JSONTreeRow: View {
    let node: JSONValueTreeNode
    let isExpanded: Bool
    let isSelected: Bool
    let onToggle: () -> Void
    let onSelect: () -> Void
    let onDoubleTap: () -> Void
    let onCopyPath: () -> Void
    let onCopyValue: () -> Void
    let onCopyKey: (() -> Void)?

    @State private var hovered = false

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 0) {
                ForEach(0..<node.depth, id: \.self) { _ in
                    Rectangle()
                        .fill(Theme.Colors.separator)
                        .frame(width: 1, height: 20)
                        .padding(.horizontal, 8)
                }
            }

            if node.isContainer {
                Button(action: onToggle) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 14, height: 14)
                }
                .buttonStyle(.plain)
            } else {
                Spacer().frame(width: 14)
            }

            labelContent
            Spacer(minLength: 8)

            if hovered {
                HStack(spacing: 4) {
                    if let onCopyKey {
                        TreeActionIcon(symbol: "key", label: "Copy Key", action: onCopyKey)
                    }
                    TreeActionIcon(symbol: "link", label: "Copy Path", action: onCopyPath)
                    TreeActionIcon(symbol: "doc.on.doc", label: "Copy Value", action: onCopyValue)
                }
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isSelected ? Theme.Colors.selection : (hovered ? Theme.Colors.rowHover : .clear))
        )
        .contentShape(Rectangle())
        .onHover { hovered = $0 }
        .onTapGesture(count: 2, perform: onDoubleTap)
        .onTapGesture(perform: onSelect)
    }

    @ViewBuilder
    private var labelContent: some View {
        HStack(spacing: 4) {
            if let key = node.key {
                Text(verbatim: "\"\(key)\":")
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(Theme.Colors.Syntax.property)
                    .lineLimit(1)
            } else if let index = node.index {
                Text(verbatim: "[\(index)]")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.secondary)
            } else {
                Text(verbatim: "$")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            valueSummary
        }
    }

    @ViewBuilder
    private var valueSummary: some View {
        switch node.value {
        case .object:
            Text(verbatim: node.childCount == 0 ? "{}" : "{\(node.childCount)}")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
        case .array:
            Text(verbatim: node.childCount == 0 ? "[]" : "[\(node.childCount)]")
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(.secondary)
        case .string(let text):
            Text(verbatim: JSONSerializer.escapeString(text))
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(Theme.Colors.Syntax.string)
                .lineLimit(1)
                .truncationMode(.tail)
        case .number(let lexeme):
            Text(verbatim: lexeme)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(Theme.Colors.Syntax.number)
        case .bool(let flag):
            Text(verbatim: flag ? "true" : "false")
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(Theme.Colors.Syntax.keyword)
        case .null:
            Text(verbatim: "null")
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(Theme.Colors.Syntax.keyword)
        }
    }
}

private struct TreeActionIcon: View {
    let symbol: String
    let label: LocalizedStringResource
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(hovered ? Theme.Colors.textPrimary : Theme.Colors.textSecondary)
                .frame(width: 20, height: 20)
                .background(Circle().fill(hovered ? Theme.Colors.controlHover : .clear))
        }
        .buttonStyle(.plain)
        .help(label.resolved())
        .accessibilityLabel(label.resolved())
        .onHover { hovered = $0 }
    }
}
