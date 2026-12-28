import AppKit
import SwiftUI

struct JSONToolWindowView: View {
    enum ViewMode: String, CaseIterable, Identifiable {
        case code
        case tree
        case split
        var id: String { rawValue }
    }

    let coordinator: JSONToolCoordinator
    let initialText: String
    let seedToken: UUID
    let isDetached: Bool

    static let initialSize = CGSize(width: 960, height: 700)

    @State private var text = ""
    @State private var viewMode: ViewMode = .code
    @State private var options = JSONFormatOptions()
    @State private var wordWrap = false

    @State private var parsedValue: JSONDocumentValue?
    @State private var parseError: JSONToolError?
    @State private var stats = JSONDocumentStats.compute(text: "", value: nil)
    @State private var canRepair = false
    @State private var treeRoot: JSONValueTreeNode?

    @State private var showFind = false
    @State private var searchQuery = ""
    @State private var caseSensitive = false
    @State private var searchMatches: [JSONTextMatch] = []
    @State private var selectedMatch = 0
    @FocusState private var findFieldFocused: Bool

    @State private var filter = ""
    @State private var filterResult: String?
    @State private var filterResultIsJSON = false
    @State private var filterError: String?
    @State private var exportFormat: JSONExportFormat?

    @State private var foldingCommand: JSONFoldingCommand?
    @State private var scrollTarget: JSONScrollTarget?
    @State private var cursorLine = 1
    @State private var cursorColumn = 1

    @State private var toast: ToastState?
    @State private var toastTask: Task<Void, Never>?
    @State private var analysisTask: Task<Void, Never>?
    @State private var filterTask: Task<Void, Never>?
    @State private var hostWindow: NSWindow?
    @State private var shortcutMonitor: Any?

    @Environment(\.colorScheme) private var colorScheme

    private var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var hasFilter: Bool {
        !filter.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
    private var showsRightPane: Bool {
        exportFormat != nil || hasFilter || viewMode == .split
    }

    var body: some View {
        ZStack {
            Theme.Colors.cardFill
            VStack(spacing: 0) {
                toolbar
                Divider().overlay(Theme.Colors.separator)
                if showFind {
                    findBar
                    Divider().overlay(Theme.Colors.separator)
                }
                mainContent
                if hasContent, let error = parseError {
                    errorBanner(error)
                } else if let filterError {
                    filterErrorBanner(filterError)
                }
                Divider().overlay(Theme.Colors.separator)
                filterBar
                Divider().overlay(Theme.Colors.separator)
                statusBar
            }
        }
        .background(JSONHostWindowFinder(window: $hostWindow))
        .overlay(alignment: .bottom) {
            if let toast { toastView(toast) }
        }
        .onAppear {
            seedText()
            if !isDetached {
                coordinator.onPaletteEscape = { handleEscape() }
            }
            installShortcutMonitor()
        }
        .onChange(of: seedToken) { _, _ in
            seedText(force: true)
        }
        .onChange(of: text) { _, newValue in
            coordinator.currentText = newValue
            scheduleAnalysis(for: newValue)
            updateSearchMatches()
            if hasFilter { scheduleFilter() }
        }
        .onChange(of: options.sortKeys) { _, _ in
            rebuildTree()
        }
        .onChange(of: searchQuery) { _, _ in updateSearchMatches() }
        .onChange(of: caseSensitive) { _, _ in updateSearchMatches() }
        .onChange(of: filter) { _, _ in
            if hasFilter {
                scheduleFilter()
            } else {
                filterTask?.cancel()
                filterResult = nil
                filterError = nil
                filterResultIsJSON = false
            }
        }
        .onChange(of: foldingCommand) { _, newValue in
            guard newValue != nil else { return }
            Task { @MainActor in foldingCommand = nil }
        }
        .onDisappear {
            analysisTask?.cancel()
            filterTask?.cancel()
            toastTask?.cancel()
            if !isDetached { coordinator.onPaletteEscape = nil }
            if let shortcutMonitor { NSEvent.removeMonitor(shortcutMonitor) }
            shortcutMonitor = nil
        }
    }

    // MARK: - Toolbar

    private var toolbar: some View {
        HStack(spacing: isDetached ? 8 : 6) {
            Picker("", selection: $viewMode) {
                Text("Code").tag(ViewMode.code)
                Text("Tree").tag(ViewMode.tree)
                Text("Split").tag(ViewMode.split)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: isDetached ? 186 : 148)

            Divider().frame(height: 18)

            HStack(spacing: isDetached ? 4 : 3) {
                JSONToolbarButton(
                    symbol: "text.alignleft", label: "Format",
                    enabled: parsedValue != nil, compact: !isDetached
                ) {
                    formatDocument()
                }
                JSONToolbarButton(
                    symbol: "arrow.up.and.down.text.horizontal", label: "Minify",
                    enabled: parsedValue != nil, compact: !isDetached
                ) {
                    minifyDocument()
                }
                JSONToolbarButton(
                    symbol: "wrench.and.screwdriver",
                    label: "Repair",
                    enabled: canRepair,
                    tinted: canRepair && parseError != nil,
                    compact: !isDetached
                ) {
                    repairDocument()
                }
                JSONToolbarButton(
                    symbol: "quote.bubble", label: "Unescape",
                    enabled: hasContent, compact: !isDetached
                ) {
                    unescapeDocument()
                }
                convertMenu
                if viewMode != .tree {
                    foldMenu
                }
            }

            Spacer(minLength: isDetached ? 8 : 4)

            HStack(spacing: isDetached ? 4 : 3) {
                JSONToolbarIconButton(
                    symbol: "magnifyingglass", label: "Find",
                    active: showFind, compact: !isDetached
                ) {
                    toggleFind()
                }
                JSONToolbarIconButton(
                    symbol: "doc.on.doc", label: "Copy",
                    active: false, compact: !isDetached
                ) {
                    copyDocument()
                }
                JSONToolbarIconButton(
                    symbol: "doc.on.clipboard", label: "Paste",
                    active: false, compact: !isDetached
                ) {
                    pasteFromClipboard()
                }
                moreMenu
            }
        }
        .padding(.horizontal, isDetached ? 12 : 10)
        .padding(.vertical, 7)
        .background(Theme.Colors.controlSurface.opacity(0.35))
    }

    private var convertMenu: some View {
        Menu {
            ForEach(JSONExportFormat.allCases) { format in
                Button(exportTitle(for: format)) {
                    exportFormat = format
                }
                .disabled(parsedValue == nil)
            }
            Divider()
            Button("Copy Minified") { copyMinified() }
                .disabled(parsedValue == nil)
            Button("Copy Escaped") { copyEscaped() }
                .disabled(parsedValue == nil)
        } label: {
            Label("Convert", systemImage: "arrow.triangle.2.circlepath")
                .font(.system(size: isDetached ? 11.5 : 11, weight: .medium))
                .padding(.horizontal, isDetached ? 8 : 6)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.Colors.controlSurface))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(parsedValue == nil)
    }

    private var foldMenu: some View {
        Menu {
            Button("Collapse All") { foldingCommand = .collapseAll }
            Button("Expand All") { foldingCommand = .expandAll }
        } label: {
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 11, weight: .medium))
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Theme.Colors.controlSurface))
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(String(localized: "Fold or unfold containers"))
    }

    private var moreMenu: some View {
        Menu {
            Button("Open File…") { openFile() }
            Button("Save As…") { saveFile() }
                .disabled(!hasContent)
            Divider()
            Menu("Indent") {
                ForEach(JSONFormatOptions.Indent.allCases) { choice in
                    Button {
                        options.indent = choice
                    } label: {
                        if options.indent == choice {
                            Label(indentMenuTitle(choice), systemImage: "checkmark")
                        } else {
                            Text(indentMenuTitle(choice))
                        }
                    }
                }
            }
            Toggle("Sort Keys", isOn: $options.sortKeys)
            Toggle("Word Wrap", isOn: $wordWrap)
            Divider()
            Button("Sample JSON") { loadSample() }
            Button("Clear", role: .destructive) { clearDocument() }
                .disabled(!hasContent)
            if !isDetached {
                Divider()
                Button("Open in Window") {
                    coordinator.showDetached()
                    coordinator.closePanel()
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 13, weight: .medium))
                .frame(width: isDetached ? 26 : 24, height: 24)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(String(localized: "More actions"))
    }

    // MARK: - Find Bar

    private var findBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            TextField("Find in JSON…", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, design: .monospaced))
                .focused($findFieldFocused)
                .onSubmit {
                    stepMatch(forward: !NSEvent.modifierFlags.contains(.shift))
                }
            Toggle(isOn: $caseSensitive) {
                Text(verbatim: "Aa")
                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help(String(localized: "Match Case"))

            Text(verbatim: matchCounterText)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(minWidth: 44, alignment: .trailing)

            Button { stepMatch(forward: false) } label: {
                Image(systemName: "chevron.up").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .disabled(searchMatches.isEmpty)

            Button { stepMatch(forward: true) } label: {
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .disabled(searchMatches.isEmpty)

            Button {
                showFind = false
                searchQuery = ""
            } label: {
                Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.Colors.controlSurface.opacity(0.55))
    }

    // MARK: - Main Content

    private var mainContent: some View {
        HStack(spacing: 0) {
            if viewMode == .tree {
                JSONTreeView(
                    root: treeRoot,
                    searchQuery: searchQuery,
                    canRepair: canRepair,
                    onCopy: { value, toastMessage in
                        coordinator.copy(value)
                        showToast(toastMessage)
                    },
                    onRepair: { repairDocument() })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                JSONSyntaxEditor(
                    text: $text,
                    indent: options.indent,
                    wordWrap: wordWrap,
                    foldingCommand: foldingCommand,
                    scrollTarget: scrollTarget,
                    errorLine: hasContent ? parseError?.line : nil,
                    colorScheme: colorScheme,
                    keyMatches: searchMatches,
                    selectedKeyMatch: selectedMatch,
                    onCursorChange: { line, column in
                        cursorLine = line
                        cursorColumn = column
                    },
                    onSmartPaste: { raw in
                        guard let converted = JSONImport.convert(raw, options: options) else { return nil }
                        showToast(importToastMessage(converted.format))
                        return converted.json
                    })
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background((colorScheme == .dark ? Color.black : Color.white).opacity(0.38))
                    .overlay {
                        if !hasContent { emptyPlaceholder }
                    }
            }

            if showsRightPane {
                Divider().overlay(Theme.Colors.separator)
                rightPane
                    .frame(minWidth: isDetached ? 260 : 220, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    @ViewBuilder
    private var rightPane: some View {
        if let exportFormat {
            outputPreviewPane(
                title: exportTitle(for: exportFormat),
                text: parsedValue.map { JSONConverters.convert($0, to: exportFormat) } ?? "",
                isJSON: false,
                canApply: false,
                onApply: {},
                onClose: { self.exportFormat = nil })
        } else if hasFilter {
            outputPreviewPane(
                title: String(localized: "Filter Result"),
                text: filterResult ?? "",
                isJSON: filterResultIsJSON,
                canApply: filterResultIsJSON && !(filterResult ?? "").isEmpty,
                onApply: {
                    if let filterResult, !filterResult.isEmpty {
                        text = filterResult
                        filter = ""
                        showToast(String(localized: "Applied filter result"))
                    }
                },
                onClose: { filter = "" })
        } else {
            JSONTreeView(
                root: treeRoot,
                searchQuery: searchQuery,
                canRepair: canRepair,
                onCopy: { value, toastMessage in
                    coordinator.copy(value)
                    showToast(toastMessage)
                },
                onRepair: { repairDocument() })
        }
    }

    private func outputPreviewPane(
        title: String,
        text output: String,
        isJSON: Bool,
        canApply: Bool,
        onApply: @escaping () -> Void,
        onClose: @escaping () -> Void
    ) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if canApply {
                    Button("Apply", action: onApply)
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                }
                Button {
                    coordinator.copy(output)
                    showToast(String(localized: "Copied output"))
                } label: {
                    Label("Copy", systemImage: "doc.on.doc")
                        .font(.system(size: 11))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(Theme.Colors.controlSurface.opacity(0.45))

            Divider().overlay(Theme.Colors.separator)

            JSONOutputEditor(
                text: output,
                isJSON: isJSON,
                wordWrap: wordWrap,
                colorScheme: colorScheme)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var emptyPlaceholder: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Paste JSON, escaped JSON, URL params, XML, or YAML")
                .font(.system(size: 13.5))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("Paste") { pasteFromClipboard() }
                Button("Sample JSON") { loadSample() }
                Button("Open File…") { openFile() }
            }
            .controlSize(.small)
        }
        .padding(.leading, 62)
        .padding(.top, 26)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func errorBanner(_ error: JSONToolError) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(Theme.Colors.destructive)
            Text(verbatim: "Ln \(error.line), Col \(error.column): \(error.message)")
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Theme.Colors.destructive)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("Jump") {
                if viewMode == .tree { viewMode = .code }
                scrollTarget = JSONScrollTarget(line: error.line, column: error.column)
            }
            .controlSize(.small)
            if canRepair {
                Button("Auto Repair") { repairDocument() }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.Colors.destructive.opacity(colorScheme == .dark ? 0.14 : 0.09))
    }

    private func filterErrorBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.circle")
                .font(.system(size: 12))
                .foregroundStyle(.orange)
            Text(verbatim: message)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(.orange)
                .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color.orange.opacity(colorScheme == .dark ? 0.12 : 0.08))
    }

    // MARK: - Filter & Status Bars

    private var filterBar: some View {
        HStack(spacing: 8) {
            Text(verbatim: "this")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(RoundedRectangle(cornerRadius: 4).fill(Theme.Colors.controlSurface))

            TextField(".items[0].name  or  .map(x => x.id)", text: $filter)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, design: .monospaced))

            if hasFilter {
                Button {
                    filter = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Theme.Colors.controlSurface.opacity(0.28))
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            if !hasContent {
                Text("Ready")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            } else if let error = parseError {
                Button {
                    if viewMode == .tree { viewMode = .code }
                    scrollTarget = JSONScrollTarget(line: error.line, column: error.column)
                } label: {
                    HStack(spacing: 4) {
                        Circle().fill(Theme.Colors.destructive).frame(width: 6, height: 6)
                        Text(verbatim: "Ln \(error.line), Col \(error.column)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(Theme.Colors.destructive)
                    }
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 4) {
                    Circle().fill(Theme.Colors.success).frame(width: 6, height: 6)
                    Text("Valid")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }
            }

            if let summary = rootSummaryText {
                Text(verbatim: summary)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Text(verbatim: "\(formattedBytes) · \(stats.lines) ln")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.tertiary)

            Spacer(minLength: 8)

            Text(verbatim: "Ln \(cursorLine), Col \(cursorColumn)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.secondary)

            Button {
                cycleIndent()
            } label: {
                Text(verbatim: options.indent.badgeLabel)
                    .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Theme.Colors.controlSurface))
            }
            .buttonStyle(.plain)
            .help(String(localized: "Cycle indentation"))

            Button {
                options.sortKeys.toggle()
            } label: {
                Text("Sort")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(options.sortKeys ? Color.accentColor : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Theme.Colors.controlSurface))
            }
            .buttonStyle(.plain)

            Button {
                wordWrap.toggle()
            } label: {
                Text("Wrap")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(wordWrap ? Color.accentColor : .secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Theme.Colors.controlSurface))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Theme.Colors.controlSurface.opacity(0.45))
    }

    // MARK: - Actions & Analysis

    private func seedText(force: Bool = false) {
        guard force || text.isEmpty, !initialText.isEmpty else { return }
        if let converted = JSONImport.convert(initialText, options: options) {
            text = converted.json
            showToast(importToastMessage(converted.format))
        } else if let formatted = try? JSONTool.format(initialText, options: options) {
            text = formatted
        } else {
            text = initialText
        }
        runAnalysis(for: text)
    }

    private func scheduleAnalysis(for snapshot: String) {
        analysisTask?.cancel()
        analysisTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled, text == snapshot else { return }
            runAnalysis(for: snapshot)
        }
    }

    private func runAnalysis(for snapshot: String) {
        let trimmed = snapshot.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            parsedValue = nil
            parseError = nil
            canRepair = false
            treeRoot = nil
            stats = JSONDocumentStats.compute(text: snapshot, value: nil)
            return
        }
        do {
            let value = try JSONTool.parseValue(snapshot)
            parsedValue = value
            parseError = nil
            canRepair = false
            stats = JSONDocumentStats.compute(text: snapshot, value: value)
            treeRoot = JSONValueTreeNode.build(from: value, sortKeys: options.sortKeys)
        } catch let error as JSONToolError {
            parsedValue = nil
            parseError = error
            canRepair = JSONRepair.repair(snapshot, options: options) != nil
            treeRoot = nil
            stats = JSONDocumentStats.compute(text: snapshot, value: nil)
        } catch {
            parsedValue = nil
            parseError = JSONToolError(message: error.localizedDescription, line: 1, column: 1)
            canRepair = false
            treeRoot = nil
            stats = JSONDocumentStats.compute(text: snapshot, value: nil)
        }
    }

    private func rebuildTree() {
        guard let parsedValue else { return }
        treeRoot = JSONValueTreeNode.build(from: parsedValue, sortKeys: options.sortKeys)
    }

    private func formatDocument() {
        do {
            text = try JSONTool.format(text, options: options)
            showToast(String(localized: "Formatted JSON"))
        } catch let error as JSONToolError {
            parseError = error
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func minifyDocument() {
        do {
            text = try JSONTool.compact(text, sortKeys: options.sortKeys)
            showToast(String(localized: "Minified JSON"))
        } catch let error as JSONToolError {
            parseError = error
        } catch {
            showToast(error.localizedDescription)
        }
    }

    private func repairDocument() {
        if let repaired = JSONRepair.repair(text, options: options) {
            text = repaired
            showToast(String(localized: "Repaired JSON"))
        } else if let converted = JSONImport.convert(text, options: options) {
            text = converted.json
            showToast(importToastMessage(converted.format))
        } else {
            showToast(String(localized: "Couldn't repair JSON"))
        }
    }

    private func unescapeDocument() {
        do {
            text = try JSONTool.unescape(text)
            showToast(String(localized: "Unescaped JSON"))
        } catch {
            showToast(String(localized: "Not an escaped JSON string"))
        }
    }

    private func copyDocument() {
        guard hasContent else { return }
        coordinator.copy(text)
        showToast(String(localized: "Copied"))
    }

    private func copyMinified() {
        guard let value = parsedValue else { return }
        coordinator.copy(JSONSerializer.compact(value, sortKeys: options.sortKeys))
        showToast(String(localized: "Copied minified JSON"))
    }

    private func copyEscaped() {
        guard let escaped = try? JSONTool.escape(text) else { return }
        coordinator.copy(escaped)
        showToast(String(localized: "Copied escaped JSON"))
    }

    private func pasteFromClipboard() {
        guard let raw = coordinator.readPasteboard(), !raw.isEmpty else { return }
        if let converted = JSONImport.convert(raw, options: options) {
            text = converted.json
            showToast(importToastMessage(converted.format))
        } else if let formatted = try? JSONTool.format(raw, options: options) {
            text = formatted
            showToast(String(localized: "Formatted JSON"))
        } else {
            text = raw
        }
    }

    private func openFile() {
        Task { @MainActor in
            guard let content = await coordinator.openFile() else { return }
            if let formatted = try? JSONTool.format(content, options: options) {
                text = formatted
            } else {
                text = content
            }
            showToast(String(localized: "Loaded JSON file"))
        }
    }

    private func saveFile() {
        Task { @MainActor in
            if await coordinator.saveFile(text) {
                showToast(String(localized: "Saved JSON file"))
            }
        }
    }

    private func loadSample() {
        text = Self.sampleJSON
        runAnalysis(for: Self.sampleJSON)
    }

    private func clearDocument() {
        text = ""
        filter = ""
        searchQuery = ""
        exportFormat = nil
    }

    private func cycleIndent() {
        let all = JSONFormatOptions.Indent.allCases
        let current = all.firstIndex(of: options.indent) ?? 0
        options.indent = all[(current + 1) % all.count]
        if parsedValue != nil, let formatted = try? JSONTool.format(text, options: options) {
            text = formatted
        }
    }

    private func toggleFind() {
        showFind.toggle()
        if showFind {
            findFieldFocused = true
        } else {
            searchQuery = ""
        }
    }

    private func scheduleFilter() {
        filterTask?.cancel()
        let expression = filter
        let snapshot = text
        filterTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(160))
            guard !Task.isCancelled, filter == expression, text == snapshot else { return }
            applyFilter(expression: expression, snapshot: snapshot)
        }
    }

    private func applyFilter(expression: String, snapshot: String) {
        let expr = expression.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !expr.isEmpty else {
            filterResult = nil
            filterError = nil
            filterResultIsJSON = false
            return
        }
        do {
            let result = try JSONTool.filter(snapshot, expression: expr)
            if let str = result as? String {
                filterResult = str
                filterResultIsJSON = false
            } else {
                let value = JSONDocumentValue.fromFoundationObject(result)
                filterResult = JSONSerializer.format(value, options: options)
                filterResultIsJSON = true
            }
            filterError = nil
        } catch {
            filterResult = nil
            filterResultIsJSON = false
            filterError = (error as? JSONToolError)?.message ?? error.localizedDescription
        }
    }

    private func updateSearchMatches() {
        let previous = selectedMatch
        searchMatches = JSONTool.textMatches(text, query: searchQuery, caseSensitive: caseSensitive)
        selectedMatch = searchMatches.isEmpty ? 0 : min(previous, searchMatches.count - 1)
    }

    private func stepMatch(forward: Bool) {
        guard !searchMatches.isEmpty else { return }
        if forward {
            selectedMatch = (selectedMatch + 1) % searchMatches.count
        } else {
            selectedMatch = (selectedMatch - 1 + searchMatches.count) % searchMatches.count
        }
    }

    private func handleEscape() -> Bool {
        if showFind {
            showFind = false
            searchQuery = ""
            return true
        }
        if exportFormat != nil {
            exportFormat = nil
            return true
        }
        if hasFilter {
            filter = ""
            return true
        }
        return false
    }

    private func installShortcutMonitor() {
        guard shortcutMonitor == nil else { return }
        shortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
            guard let hostWindow, event.window == hostWindow else { return event }
            let mods = event.modifierFlags.intersection([.command, .option, .shift, .control])
            let key = event.charactersIgnoringModifiers?.lowercased() ?? ""

            if event.keyCode == 53, isDetached, handleEscape() { return nil }
            if mods == [.command], key == "f" { toggleFind(); return nil }
            if mods == [.command, .shift] || mods == [.option], key == "f", parsedValue != nil {
                formatDocument(); return nil
            }
            if mods == [.command, .shift], key == "m", parsedValue != nil {
                minifyDocument(); return nil
            }
            if mods == [.command, .shift], key == "r", canRepair {
                repairDocument(); return nil
            }
            if mods == [.option], key == "c", parsedValue != nil {
                copyMinified(); return nil
            }
            if mods == [.option], key == "\\", parsedValue != nil {
                copyEscaped(); return nil
            }
            if mods == [.option], key == "[" { foldingCommand = .collapseAll; return nil }
            if mods == [.option], key == "]" { foldingCommand = .expandAll; return nil }
            if mods == [.command], key == "o" { openFile(); return nil }
            if mods == [.command], key == "s", hasContent { saveFile(); return nil }
            if mods == [.command], key == "1" { viewMode = .code; return nil }
            if mods == [.command], key == "2" { viewMode = .tree; return nil }
            if mods == [.command], key == "3" { viewMode = .split; return nil }
            return event
        }
    }

    // MARK: - Formatting Helpers

    private var matchCounterText: String {
        if searchMatches.isEmpty { return "0" }
        return "\(selectedMatch + 1)/\(searchMatches.count)"
    }

    private var formattedBytes: String {
        Int64(stats.bytes).formatted(.byteCount(style: .file))
    }

    private var rootSummaryText: String? {
        guard let rootKind = stats.rootKind else { return nil }
        switch rootKind {
        case .object(let count): return "Object{\(count)}"
        case .array(let count): return "Array[\(count)]"
        case .string: return "String"
        case .number: return "Number"
        case .bool: return "Boolean"
        case .null: return "Null"
        }
    }

    private func exportTitle(for format: JSONExportFormat) -> String {
        switch format {
        case .typeScript: return "TypeScript"
        case .swiftCodable: return "Swift Codable"
        case .yaml: return "YAML"
        case .xml: return "XML"
        case .urlQuery: return "URL Query"
        }
    }

    private func indentMenuTitle(_ indent: JSONFormatOptions.Indent) -> LocalizedStringKey {
        switch indent {
        case .twoSpaces: return "2 Spaces"
        case .fourSpaces: return "4 Spaces"
        case .tab: return "Tab"
        }
    }

    private func importToastMessage(_ format: JSONImport.SourceFormat) -> String {
        switch format {
        case .escapedJSON: return String(localized: "Unescaped JSON")
        case .urlParams: return String(localized: "Converted URL params to JSON")
        case .xml: return String(localized: "Converted XML to JSON")
        case .yaml: return String(localized: "Converted YAML to JSON")
        case .relaxedJSON: return String(localized: "Repaired JSON")
        }
    }

    private struct ToastState: Equatable {
        let message: String
        let id = UUID()
    }

    private func showToast(_ message: String) {
        let state = ToastState(message: message)
        withAnimation(.easeOut(duration: 0.16)) { toast = state }
        toastTask?.cancel()
        toastTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: 0.16)) {
                if toast?.id == state.id { toast = nil }
            }
        }
    }

    private func toastView(_ state: ToastState) -> some View {
        Text(state.message)
            .font(.callout)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(Capsule().fill(Color.black.opacity(0.78)))
            .offset(y: -66)
            .transition(.move(edge: .bottom).combined(with: .opacity))
    }

    private static let sampleJSON = """
        {
          "service": "tinycast",
          "version": 2,
          "snowflake_id": 9007199254740993,
          "active": true,
          "note": "你好，JSON 工具",
          "website": "https://tinycast.dev/docs",
          "items": [
            { "id": 1, "name": "Alpha", "tags": ["fast", "native"] },
            { "id": 2, "name": "Beta", "ratio": 0.75, "meta": null }
          ]
        }
        """
}

private struct JSONToolbarButton: View {
    let symbol: String
    let label: LocalizedStringResource
    let enabled: Bool
    var tinted = false
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(label.resolved(), systemImage: symbol)
                .font(.system(size: compact ? 11 : 11.5, weight: .medium))
                .foregroundStyle(
                    !enabled ? Color.secondary.opacity(0.55)
                        : (tinted ? Color.orange : Theme.Colors.textPrimary))
                .padding(.horizontal, compact ? 6 : 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(tinted ? Color.orange.opacity(0.16) : Theme.Colors.controlSurface))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

private struct JSONToolbarIconButton: View {
    let symbol: String
    let label: LocalizedStringResource
    let active: Bool
    var compact = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(active ? Color.accentColor : Theme.Colors.textSecondary)
                .frame(width: compact ? 24 : 26, height: 24)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(active ? Color.accentColor.opacity(0.16) : .clear))
        }
        .buttonStyle(.plain)
        .help(label.resolved())
        .accessibilityLabel(label.resolved())
    }
}

private struct JSONHostWindowFinder: NSViewRepresentable {
    @Binding var window: NSWindow?

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        Task { @MainActor in window = view.window }
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if window !== nsView.window {
            Task { @MainActor in window = nsView.window }
        }
    }
}
