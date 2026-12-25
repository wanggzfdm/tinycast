import AppKit
import SwiftUI

enum JSONFoldingCommand: Equatable {
    case collapseAll
    case expandAll
}

struct JSONScrollTarget: Equatable {
    let line: Int
    let column: Int
    let id = UUID()
}

private enum JSONSyntaxPalette {
    static func color(_ kind: JSONSyntaxKind, isDark: Bool) -> NSColor {
        switch kind {
        case .key: return rgb(isDark ? 0x6BBCDD : 0x0F68A0)
        case .string: return rgb(isDark ? 0xFC6A5D : 0xD12F1B)
        case .number: return rgb(isDark ? 0xD0BF69 : 0x272AD8)
        case .bool, .null: return rgb(isDark ? 0xFC5FA3 : 0xAD3DA4)
        case .punctuation: return .secondaryLabelColor
        }
    }

    static func rgb(_ hex: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: alpha)
    }

    static func findMatch(isDark: Bool) -> NSColor {
        NSColor.systemYellow.withAlphaComponent(isDark ? 0.28 : 0.36)
    }

    static func findCurrent(isDark: Bool) -> NSColor {
        NSColor.systemYellow.withAlphaComponent(isDark ? 0.88 : 0.92)
    }

    static func bracketMatch(isDark: Bool) -> NSColor {
        rgb(isDark ? 0xFFFFFF : 0x000000, alpha: isDark ? 0.16 : 0.11)
    }
}

final class JSONTextView: NSTextView {
    var indentString = "  "
    var onSmartPaste: ((String) -> String?)?

    override func insertTab(_ sender: Any?) {
        insertText(indentString, replacementRange: selectedRange())
    }

    override func insertNewline(_ sender: Any?) {
        let source = string as NSString
        let range = selectedRange()
        let lineRange = source.lineRange(for: NSRange(location: range.location, length: 0))
        let lineText = source.substring(with: lineRange)
        let baseIndent = String(lineText.prefix { $0 == " " || $0 == "\t" })
        let prevChar = range.location > 0 ? source.character(at: range.location - 1) : 0
        let nextChar = range.location < source.length ? source.character(at: range.location) : 0
        let opens = prevChar == 0x7B || prevChar == 0x5B
        let closes = (prevChar == 0x7B && nextChar == 0x7D) || (prevChar == 0x5B && nextChar == 0x5D)

        if closes {
            let inner = "\n\(baseIndent)\(indentString)"
            let inserted = "\(inner)\n\(baseIndent)"
            insertText(inserted, replacementRange: range)
            let caret = range.location + inner.utf16.count
            setSelectedRange(NSRange(location: caret, length: 0))
        } else if opens {
            insertText("\n\(baseIndent)\(indentString)", replacementRange: range)
        } else {
            insertText("\n\(baseIndent)", replacementRange: range)
        }
    }

    override func paste(_ sender: Any?) {
        let isEmpty = string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        if isEmpty,
            let raw = NSPasteboard.general.string(forType: .string),
            let converted = onSmartPaste?(raw)
        {
            insertText(converted, replacementRange: selectedRange())
            return
        }
        super.paste(sender)
    }
}

struct JSONOutputEditor: NSViewRepresentable {
    let text: String
    let isJSON: Bool
    let wordWrap: Bool
    let colorScheme: ColorScheme

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = !wordWrap
        scroll.borderType = .noBorder
        scroll.drawsBackground = false

        let editor = NSTextView()
        editor.isEditable = false
        editor.isSelectable = true
        editor.isRichText = true
        editor.font = NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular)
        editor.textContainerInset = NSSize(width: 10, height: 10)
        editor.drawsBackground = true
        editor.isVerticallyResizable = true
        applyWrap(wordWrap, to: editor, in: scroll)
        scroll.documentView = editor
        context.coordinator.editor = editor
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let editor = context.coordinator.editor else { return }
        let isDark = colorScheme == .dark
        editor.backgroundColor = isDark
            ? NSColor(srgbRed: 0.13, green: 0.13, blue: 0.15, alpha: 0.6)
            : NSColor(srgbRed: 0.96, green: 0.965, blue: 0.975, alpha: 0.7)
        applyWrap(wordWrap, to: editor, in: scroll)

        if context.coordinator.lastText != text
            || context.coordinator.lastIsDark != isDark
            || context.coordinator.lastIsJSON != isJSON
        {
            context.coordinator.lastText = text
            context.coordinator.lastIsDark = isDark
            context.coordinator.lastIsJSON = isJSON
            let attributed = NSMutableAttributedString(
                string: text,
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular),
                    .foregroundColor: NSColor.labelColor,
                ])
            if isJSON {
                for token in JSONTool.syntaxTokens(text) where NSMaxRange(token.nsRange) <= attributed.length {
                    attributed.addAttribute(
                        .foregroundColor,
                        value: JSONSyntaxPalette.color(token.kind, isDark: isDark),
                        range: token.nsRange)
                }
            }
            editor.textStorage?.setAttributedString(attributed)
        }
    }

    private func applyWrap(_ wrap: Bool, to editor: NSTextView, in scroll: NSScrollView) {
        scroll.hasHorizontalScroller = !wrap
        editor.isHorizontallyResizable = !wrap
        editor.autoresizingMask = wrap ? [.width] : [.width, .height]
        editor.textContainer?.widthTracksTextView = wrap
        let max = CGFloat.greatestFiniteMagnitude
        if wrap {
            let width = maxOf(scroll.contentSize.width, 100)
            editor.textContainer?.containerSize = NSSize(width: width, height: max)
            if abs(editor.frame.width - width) > 1 {
                editor.setFrameSize(NSSize(width: width, height: editor.frame.height))
            }
        } else {
            editor.textContainer?.containerSize = NSSize(width: max, height: max)
        }
    }

    private func maxOf(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a > b ? a : b }

    @MainActor
    final class Coordinator: NSObject {
        weak var editor: NSTextView?
        var lastText: String?
        var lastIsDark: Bool?
        var lastIsJSON: Bool?
    }
}

struct JSONSyntaxEditor: NSViewRepresentable {
    @Binding var text: String
    var indent: JSONFormatOptions.Indent
    var wordWrap: Bool
    var foldingCommand: JSONFoldingCommand?
    var scrollTarget: JSONScrollTarget?
    var errorLine: Int?
    var colorScheme: ColorScheme
    var keyMatches: [JSONTextMatch]
    var selectedKeyMatch: Int
    var onCursorChange: (Int, Int) -> Void
    var onSmartPaste: (String) -> String?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = !wordWrap
        scroll.borderType = .noBorder
        scroll.drawsBackground = false
        scroll.hasVerticalRuler = true
        scroll.rulersVisible = true

        let editor = JSONTextView()
        editor.delegate = context.coordinator
        editor.indentString = indent.string
        editor.onSmartPaste = onSmartPaste
        editor.isRichText = true
        editor.allowsUndo = true
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        editor.textContainerInset = NSSize(width: 8, height: 10)
        editor.backgroundColor = .clear
        editor.drawsBackground = false
        editor.isVerticallyResizable = true
        applyWrap(wordWrap, to: editor, in: scroll)
        scroll.documentView = editor
        context.coordinator.editor = editor

        let ruler = JSONLineNumberRuler(scrollView: scroll, orientation: .verticalRuler)
        ruler.ruleThickness = 48
        ruler.coordinator = context.coordinator
        scroll.verticalRulerView = ruler
        context.coordinator.ruler = ruler

        context.coordinator.setText(text)
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self
        if let editor = coordinator.editor {
            editor.indentString = indent.string
            editor.onSmartPaste = onSmartPaste
            applyWrap(wordWrap, to: editor, in: scroll)
        }
        let isDark = colorScheme == .dark
        let schemeChanged = coordinator.lastIsDark != isDark
        coordinator.lastIsDark = isDark
        coordinator.errorLine = errorLine

        coordinator.setText(text)
        if schemeChanged {
            coordinator.applyTint()
        }
        if let foldingCommand {
            switch foldingCommand {
            case .collapseAll: coordinator.collapseAll()
            case .expandAll: coordinator.expandAll()
            }
        }
        coordinator.highlight(keyMatches, selected: selectedKeyMatch)
        if let scrollTarget, coordinator.lastScrollTargetID != scrollTarget.id {
            coordinator.lastScrollTargetID = scrollTarget.id
            coordinator.jump(to: scrollTarget)
        }
        coordinator.updateRulerThickness()
        coordinator.ruler?.needsDisplay = true
    }

    private func applyWrap(_ wrap: Bool, to editor: NSTextView, in scroll: NSScrollView) {
        scroll.hasHorizontalScroller = !wrap
        editor.isHorizontallyResizable = !wrap
        editor.autoresizingMask = wrap ? [.width] : [.width, .height]
        editor.textContainer?.widthTracksTextView = wrap
        let max = CGFloat.greatestFiniteMagnitude
        if wrap {
            let contentWidth = Swift.max(scroll.contentSize.width - 48, 100)
            editor.textContainer?.containerSize = NSSize(width: contentWidth, height: max)
            if abs(editor.frame.width - contentWidth) > 1 {
                editor.setFrameSize(NSSize(width: contentWidth, height: editor.frame.height))
            }
        } else {
            editor.textContainer?.containerSize = NSSize(width: max, height: max)
        }
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: JSONSyntaxEditor
        weak var editor: JSONTextView?
        weak var ruler: JSONLineNumberRuler?
        var lastIsDark: Bool?
        var errorLine: Int?
        var lastScrollTargetID: UUID?

        private var updating = false
        private var tintTask: Task<Void, Never>?
        private(set) var foldedStarts: Set<Int> = []
        private var originals: [Int: String] = [:]
        private var unfoldedText = ""
        private var searchRanges: [NSRange] = []
        private var bracketRanges: [NSRange] = []
        private var lastMatchSignature: MatchSignature?

        private var cachedText = ""
        private(set) var cachedLineNumbers: [Int] = []
        private(set) var cachedFolds: [JSONFold] = []

        private struct MatchSignature: Equatable {
            let ranges: [NSRange]
            let selected: Int
            let isDark: Bool
        }

        init(_ parent: JSONSyntaxEditor) {
            self.parent = parent
        }

        isolated deinit {
            tintTask?.cancel()
        }

        private var isDark: Bool { parent.colorScheme == .dark }

        func refreshCache(for text: String) {
            guard cachedText != text || cachedLineNumbers.isEmpty && !text.isEmpty else { return }
            cachedText = text
            cachedLineNumbers = JSONTool.lineNumbers(for: text)
            cachedFolds = JSONTool.folds(text)
        }

        func updateRulerThickness() {
            guard let ruler else { return }
            let lineCount = max(1, (cachedLineNumbers.last ?? 1))
            let digits = max(2, String(lineCount).count)
            let desired = max(48, CGFloat(digits) * 7.5 + 26)
            if abs(ruler.ruleThickness - desired) > 1 {
                ruler.ruleThickness = desired
            }
        }

        func toggleFold(at line: Int) {
            guard let editor else { return }
            refreshCache(for: editor.string)
            guard let fold = cachedFolds.first(where: { $0.line == line }) else { return }
            if foldedStarts.contains(fold.start) {
                expandFold(fold, in: editor)
            } else {
                collapseFold(fold, in: editor)
            }
            refreshCache(for: editor.string)
            applyTint()
            ruler?.needsDisplay = true
        }

        func collapseAll() {
            guard let editor else { return }
            expandAll()
            refreshCache(for: editor.string)
            let hasNested = cachedFolds.contains { $0.depth == 1 }
            let targetDepth = hasNested ? 1 : 0
            // Descending offset order keeps earlier UTF-16 ranges valid while replacing.
            let targets = cachedFolds
                .filter { $0.depth == targetDepth }
                .sorted { $0.start > $1.start }
            for fold in targets {
                collapseFold(fold, in: editor)
            }
            refreshCache(for: editor.string)
            applyTint()
            ruler?.needsDisplay = true
        }

        func expandAll() {
            guard let editor, !foldedStarts.isEmpty else { return }
            updating = true
            defer { updating = false }
            editor.textStorage?.setAttributedString(plainAttributed(unfoldedText))
            foldedStarts.removeAll()
            originals.removeAll()
            refreshCache(for: unfoldedText)
            applyTint(to: unfoldedText)
            ruler?.needsDisplay = true
        }

        private func collapseFold(_ fold: JSONFold, in editor: NSTextView) {
            let source = editor.string as NSString
            let interior = NSRange(location: fold.start + 1, length: fold.end - fold.start - 1)
            guard interior.length > 0, NSMaxRange(interior) <= source.length else { return }
            originals[fold.start] = source.substring(with: interior)
            replace(in: editor, range: interior, with: "…")
            foldedStarts.insert(fold.start)
        }

        private func expandFold(_ fold: JSONFold, in editor: NSTextView) {
            guard let original = originals.removeValue(forKey: fold.start) else { return }
            let interior = NSRange(location: fold.start + 1, length: fold.end - fold.start - 1)
            guard NSMaxRange(interior) <= (editor.string as NSString).length else { return }
            replace(in: editor, range: interior, with: original)
            foldedStarts.remove(fold.start)
        }

        private func replace(in editor: NSTextView, range: NSRange, with string: String) {
            updating = true
            defer { updating = false }
            guard let storage = editor.textStorage else { return }
            storage.replaceCharacters(in: range, with: plainAttributed(string))
            editor.layoutManager?.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
        }

        func textView(
            _ textView: NSTextView,
            shouldChangeTextIn affectedCharRange: NSRange,
            replacementString: String?
        ) -> Bool {
            guard !updating, !foldedStarts.isEmpty, let replacementString, let editor else {
                return true
            }
            let shifted = unfoldedLocation(for: affectedCharRange.location)
            let touchesPlaceholder = originals.keys.contains { affectedCharRange.location == $0 + 1 }
            expandAll()
            if touchesPlaceholder {
                let safe = min(shifted, unfoldedText.utf16.count)
                editor.setSelectedRange(NSRange(location: safe, length: 0))
                return false
            }
            let endShifted = unfoldedLocation(for: NSMaxRange(affectedCharRange))
            let safeStart = min(max(0, shifted), unfoldedText.utf16.count)
            let safeLength = max(0, min(endShifted, unfoldedText.utf16.count) - safeStart)
            editor.insertText(replacementString, replacementRange: NSRange(location: safeStart, length: safeLength))
            return false
        }

        private func unfoldedLocation(for foldedLocation: Int) -> Int {
            var delta = 0
            for start in foldedStarts.sorted() {
                if start + 1 < foldedLocation, let original = originals[start] {
                    delta += original.utf16.count - 1
                }
            }
            return foldedLocation + delta
        }

        func textDidChange(_ notification: Notification) {
            guard !updating, let editor else { return }
            let value = editor.string
            foldedStarts.removeAll()
            originals.removeAll()
            unfoldedText = value
            refreshCache(for: value)
            lastMatchSignature = nil
            parent.text = value
            updateRulerThickness()
            ruler?.needsDisplay = true
            scheduleTint()
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !updating, let editor else { return }
            let range = editor.selectedRange()
            let (line, column) = JSONTool.lineColumn(in: editor.string, utf16Offset: range.location)
            parent.onCursorChange(line, column)
            updateBracketHighlight(in: editor, at: range.location)
        }

        func setText(_ value: String) {
            guard let editor, !updating else { return }
            if !foldedStarts.isEmpty, value == unfoldedText { return }
            guard editor.string != value else {
                refreshCache(for: value)
                return
            }
            updating = true
            defer { updating = false }
            foldedStarts.removeAll()
            originals.removeAll()
            unfoldedText = value
            lastMatchSignature = nil
            searchRanges.removeAll()
            bracketRanges.removeAll()
            let selectedRange = editor.selectedRange()
            editor.undoManager?.disableUndoRegistration()
            editor.textStorage?.setAttributedString(plainAttributed(value))
            editor.undoManager?.enableUndoRegistration()
            let location = min(selectedRange.location, value.utf16.count)
            let length = min(selectedRange.length, value.utf16.count - location)
            editor.setSelectedRange(NSRange(location: location, length: length))
            refreshCache(for: value)
            applyTint(to: value)
            updateRulerThickness()
            ruler?.needsDisplay = true
        }

        func jump(to target: JSONScrollTarget) {
            guard let editor else { return }
            if !foldedStarts.isEmpty { expandAll() }
            let offset = JSONTool.utf16Offset(in: editor.string, line: target.line, column: target.column)
            let range = NSRange(location: offset, length: 0)
            editor.setSelectedRange(range)
            editor.scrollRangeToVisible(range)
            editor.window?.makeFirstResponder(editor)
        }

        private func scheduleTint() {
            tintTask?.cancel()
            tintTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(90))
                guard !Task.isCancelled else { return }
                self?.applyTint()
            }
        }

        func applyTint() {
            guard let editor else { return }
            applyTint(to: editor.string)
            lastMatchSignature = nil
            highlight(parent.keyMatches, selected: parent.selectedKeyMatch)
        }

        func highlight(_ matches: [JSONTextMatch], selected: Int) {
            guard let storage = editor?.textStorage else { return }
            let signature = MatchSignature(
                ranges: matches.map(\.range), selected: selected, isDark: isDark)
            guard signature != lastMatchSignature else { return }
            lastMatchSignature = signature

            for range in searchRanges where NSMaxRange(range) <= storage.length {
                storage.removeAttribute(.backgroundColor, range: range)
                storage.removeAttribute(.underlineStyle, range: range)
                storage.removeAttribute(.underlineColor, range: range)
            }
            if !searchRanges.isEmpty {
                applyTint(to: editor?.string ?? "")
            }
            searchRanges = matches.map(\.range)
            for (index, match) in matches.enumerated() where NSMaxRange(match.range) <= storage.length {
                if index == selected {
                    storage.addAttribute(
                        .backgroundColor, value: JSONSyntaxPalette.findCurrent(isDark: isDark),
                        range: match.range)
                    storage.addAttribute(.foregroundColor, value: NSColor.black, range: match.range)
                } else {
                    storage.addAttribute(
                        .backgroundColor, value: JSONSyntaxPalette.findMatch(isDark: isDark),
                        range: match.range)
                }
            }
            if matches.indices.contains(selected), NSMaxRange(matches[selected].range) <= storage.length {
                editor?.scrollRangeToVisible(matches[selected].range)
            }
        }

        private func updateBracketHighlight(in editor: NSTextView, at offset: Int) {
            guard let storage = editor.textStorage else { return }
            for range in bracketRanges where NSMaxRange(range) <= storage.length {
                storage.removeAttribute(.backgroundColor, range: range)
            }
            bracketRanges.removeAll()
            guard let pair = JSONTool.matchingBracket(in: editor.string, at: offset) else { return }
            let openRange = NSRange(location: pair.open, length: 1)
            let closeRange = NSRange(location: pair.close, length: 1)
            let color = JSONSyntaxPalette.bracketMatch(isDark: isDark)
            for range in [openRange, closeRange] where NSMaxRange(range) <= storage.length {
                storage.addAttribute(.backgroundColor, value: color, range: range)
                bracketRanges.append(range)
            }
        }

        private func applyTint(to value: String) {
            guard let storage = editor?.textStorage else { return }
            let fullRange = NSRange(location: 0, length: storage.length)
            storage.beginEditing()
            storage.addAttribute(.foregroundColor, value: NSColor.labelColor, range: fullRange)
            for token in JSONTool.syntaxTokens(value) where NSMaxRange(token.nsRange) <= storage.length {
                storage.addAttribute(
                    .foregroundColor,
                    value: JSONSyntaxPalette.color(token.kind, isDark: isDark),
                    range: token.nsRange)
            }
            storage.endEditing()
        }

        private func plainAttributed(_ string: String) -> NSAttributedString {
            NSAttributedString(
                string: string,
                attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
                    .foregroundColor: NSColor.labelColor,
                ])
        }
    }
}

final class JSONLineNumberRuler: NSRulerView {
    weak var coordinator: JSONSyntaxEditor.Coordinator?
    private let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let coordinator, let textView = coordinator.editor,
            let layout = textView.layoutManager, let container = textView.textContainer
        else { return }
        let visible = textView.enclosingScrollView?.contentView.bounds ?? rect
        let glyphRange = layout.glyphRange(forBoundingRect: visible, in: container)
        let lines = coordinator.cachedLineNumbers
        let foldsByLine = Dictionary(grouping: coordinator.cachedFolds, by: { $0.line })
        let errorLine = coordinator.errorLine
        let originY = textView.enclosingScrollView?.contentView.bounds.origin.y ?? 0
        var lastDrawnLine = -1

        layout.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, lineGlyphRange, _ in
            let charRange = layout.characterRange(forGlyphRange: lineGlyphRange, actualGlyphRange: nil)
            let line: Int
            if lines.isEmpty {
                line = 1
            } else {
                line = lines[min(charRange.location, lines.count - 1)]
            }
            // Wrapped continuations share one logical line number.
            guard line != lastDrawnLine else { return }
            lastDrawnLine = line

            let documentY = usedRect.minY + textView.textContainerInset.height
            let y = documentY - originY
            let baseline = y + (usedRect.height - self.font.ascender + self.font.descender) / 2
            let isError = errorLine == line

            if isError {
                NSColor.systemRed.withAlphaComponent(0.16).setFill()
                NSRect(x: 0, y: y, width: self.bounds.width, height: usedRect.height).fill()
            }

            if let fold = foldsByLine[line]?.first {
                let isCollapsed = coordinator.foldedStarts.contains(fold.start)
                let symbol = NSAttributedString(
                    string: isCollapsed ? "▸" : "▾",
                    attributes: [
                        .font: NSFont.systemFont(ofSize: 9, weight: .semibold),
                        .foregroundColor: isCollapsed ? NSColor.labelColor : NSColor.secondaryLabelColor,
                    ])
                symbol.draw(at: NSPoint(x: 6, y: baseline - 1))
            }

            let label = NSAttributedString(
                string: String(line),
                attributes: [
                    .font: self.font,
                    .foregroundColor: isError ? NSColor.systemRed : NSColor.secondaryLabelColor,
                ])
            label.draw(at: NSPoint(x: self.bounds.width - label.size().width - 8, y: baseline))
        }
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard let coordinator, let textView = coordinator.editor,
            let layout = textView.layoutManager, let container = textView.textContainer
        else {
            super.mouseDown(with: event)
            return
        }
        let visible = textView.enclosingScrollView?.contentView.bounds ?? bounds
        let glyphRange = layout.glyphRange(forBoundingRect: visible, in: container)
        let lines = coordinator.cachedLineNumbers
        let foldableLines = Set(coordinator.cachedFolds.map(\.line))
        let originY = textView.enclosingScrollView?.contentView.bounds.origin.y ?? 0
        var hitLine: Int?

        layout.enumerateLineFragments(forGlyphRange: glyphRange) { _, usedRect, _, lineGlyphRange, _ in
            let charRange = layout.characterRange(forGlyphRange: lineGlyphRange, actualGlyphRange: nil)
            let line = lines.isEmpty ? 1 : lines[min(charRange.location, lines.count - 1)]
            let y = usedRect.minY + textView.textContainerInset.height - originY
            if foldableLines.contains(line), point.x < 22, point.y >= y, point.y <= y + usedRect.height {
                hitLine = line
            }
        }
        if let hitLine {
            coordinator.toggleFold(at: hitLine)
            return
        }
        super.mouseDown(with: event)
    }
}
