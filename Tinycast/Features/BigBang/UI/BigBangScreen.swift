import SwiftUI

/// Explodes source text into word pills so the reader can pick words and act on them.
struct BigBangScreen: View {
    let source: String
    var phonetics: PhoneticsStore?
    var speech: SpeechSpeaker?
    var onSearchWeb: ((String) -> Void)?
    var onAddReminder: ((String) -> Void)?
    var onAskAI: ((String) -> Void)?
    var onOpenEntity: ((BigBangEntity) -> Void)?
    var onOpenInDictionary: ((String) -> Void)?
    var onClose: (() -> Void)?

    @State private var granularity: BigBangGranularity = .word
    @State private var tokenizedGranularity: BigBangGranularity = .word
    @State private var showPinyin = true
    @State private var hasCJK = false
    @State private var words: [BigBangWord] = []
    @State private var entities: [BigBangEntity] = []
    @State private var uniqueEntities: [BigBangEntity] = []
    @State private var selected: Set<Int> = []
    @State private var selectionAnchor: Int?
    @State private var translation: String?
    @State private var translatedSource: String?
    @State private var loading = false
    @State private var error: String?
    @State private var copied = false
    @State private var copiedReset: Task<Void, Never>?
    @State private var translationTask: Task<Void, Never>?
    @State private var translationGeneration = 0
    @State private var analysisTask: Task<Void, Never>?
    @State private var analysisGeneration = 0
    @State private var dictionaryEntry: DictionaryEntry?
    @State private var dictionaryTerm: String?
    @State private var dictionaryTask: Task<Void, Never>?
    @State private var dictionaryGeneration = 0
    @State private var resultHovered = false
    @State private var ipa: String?
    /// The text `words` was cut from, so a selection always rejoins against its own ranges.
    @State private var tokenizedSource = ""
    /// A reference box: frames feed only the drag hit-test, so writing one must not redraw.
    @State private var pillFrames = PillFrameIndex()
    @State private var dragAnchor: Int?
    @FocusState private var isFocused: Bool

    private nonisolated static let pillSpace = "pillSpace"
    private static let dictionaryDebounce = Duration.milliseconds(90)

    var body: some View {
        let currentSelection = selectedText
        let matchedEntity = BigBang.matchingEntity(for: selected, in: words, entities: entities)
        VStack(alignment: .leading, spacing: 0) {
            header
            if !uniqueEntities.isEmpty {
                Divider().overlay(Theme.Colors.separator)
                BigBangEntityBar(entities: uniqueEntities) { onOpenEntity?($0) }
            }
            Divider().overlay(Theme.Colors.separator)
            ScrollView {
                pillContainer
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .gesture(dragSelection)
                    .coordinateSpace(name: Self.pillSpace)
            }
            Divider().overlay(Theme.Colors.separator)
            footer(selectedText: currentSelection, matchedEntity: matchedEntity)
        }
        .background(Theme.Colors.cardFill)
        .frame(minWidth: 480, minHeight: 360)
        .focusable()
        .focusEffectDisabled()
        .focused($isFocused)
        .onAppear { reset(for: source) }
        .onChange(of: source) { _, newSource in reset(for: newSource) }
        .onChange(of: granularity) { _, newGranularity in
            guard newGranularity != tokenizedGranularity else { return }
            retokenize(for: newGranularity)
        }
        .onChange(of: selected) { _, _ in scheduleDictionaryLookup(for: selectedText) }
        .onDisappear {
            analysisTask?.cancel()
            dictionaryTask?.cancel()
            translationTask?.cancel()
            copiedReset?.cancel()
        }
        .onKeyPress(keys: [.return], phases: .down) { press in
            guard press.modifiers.contains(.command), !loading, !selected.isEmpty else {
                return .ignored
            }
            translateSelection()
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "aA"), phases: .down) { press in
            guard press.modifiers == .command, !words.isEmpty else { return .ignored }
            selected = BigBang.selectAll(words)
            selectionAnchor = words.first?.index
            return .handled
        }
        .onKeyPress(characters: CharacterSet(charactersIn: "cC"), phases: .down) { press in
            guard press.modifiers == .command, !selected.isEmpty else { return .ignored }
            copyToPasteboard(selectedText)
            return .handled
        }
        .onKeyPress(.escape) {
            if !selected.isEmpty {
                clearSelection()
                return .handled
            }
            guard let onClose else { return .ignored }
            onClose()
            return .handled
        }
    }

    @ViewBuilder
    private var pillContainer: some View {
        let isSentence = granularity == .sentence
        let pillViews = ForEach(words) { word in
            BigBangPill(
                word: word,
                isSelected: selected.contains(word.index),
                showPinyin: showPinyin,
                isSentence: isSentence,
                onTap: { toggle(word.index) },
                onDoubleTap: { translateSingle(word.index) }
            )
            .equatable()
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .named(Self.pillSpace))
            } action: { frame in
                pillFrames.rects[word.index] = frame
            }
        }
        if isSentence {
            // Long sentences need the scroll width proposal so they wrap instead of clipping.
            VStack(alignment: .leading, spacing: 8) { pillViews }
        } else {
            WordFlowLayout(spacing: 10) { pillViews }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "atom")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.purple)
                Text("Split Words & Translate", comment: "Big Bang window title")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.Colors.textPrimary.opacity(0.85))
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            BigBangGranularityPicker(selection: $granularity)
            if hasCJK && granularity != .sentence {
                Button {
                    showPinyin.toggle()
                } label: {
                    Text("Pinyin")
                        .font(.system(size: 11, weight: showPinyin ? .semibold : .regular))
                        .foregroundStyle(
                            showPinyin ? Theme.Colors.textPrimary : Theme.Colors.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(
                                showPinyin ? Theme.Colors.controlHover : Theme.Colors.controlSurface))
                        .overlay(Capsule().strokeBorder(Theme.Colors.border, lineWidth: 1))
                }
                .buttonStyle(.plain)
            }
            if !words.isEmpty && selected.count < words.count {
                Button("Select All") {
                    selected = BigBang.selectAll(words)
                    selectionAnchor = words.first?.index
                }
                .buttonStyle(.plain)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
            }
            if !selected.isEmpty {
                Button("Clear") { clearSelection() }
                    .buttonStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 13)
    }

    private var dragSelection: some Gesture {
        DragGesture(minimumDistance: 4, coordinateSpace: .named(Self.pillSpace))
            .onChanged { value in
                let next: Set<Int>
                if let anchor = dragAnchor {
                    next = BigBang.dragSelection(
                        tapped: hitPill(at: value.location) ?? anchor, anchor: anchor)
                } else if let start = hitPill(at: value.startLocation)
                    ?? hitPill(at: value.location) {
                    dragAnchor = start
                    selectionAnchor = start
                    next = [start]
                } else {
                    return
                }
                // A drag reports every mouse move; only a changed interval may redraw.
                if next != selected { selected = next }
            }
            .onEnded { _ in dragAnchor = nil }
    }

    private func reset(for text: String) {
        analysisTask?.cancel()
        analysisTask = nil
        analysisGeneration &+= 1
        dictionaryTask?.cancel()
        dictionaryTask = nil
        dictionaryGeneration &+= 1
        translationTask?.cancel()
        translationTask = nil
        translationGeneration &+= 1

        tokenizedSource = text
        hasCJK = BigBang.containsCJK(text)
        tokenizedGranularity = .word
        granularity = .word
        words = []
        entities = []
        uniqueEntities = []
        selected.removeAll()
        selectionAnchor = nil
        translation = nil
        translatedSource = nil
        ipa = nil
        dictionaryEntry = nil
        dictionaryTerm = nil
        error = nil
        loading = false
        pillFrames.rects.removeAll()
        isFocused = true

        let mine = analysisGeneration
        let includePinyin = hasCJK
        analysisTask = Task {
            let output = await Task.detached(priority: .userInitiated) {
                let detected = BigBang.detectEntities(in: text)
                let unique = BigBang.uniqueEntities(detected)
                let tokens = BigBang.words(
                    in: text, granularity: .word, entities: detected,
                    includePinyin: includePinyin)
                return (detected, unique, tokens)
            }.value
            guard !Task.isCancelled, mine == analysisGeneration else { return }
            entities = output.0
            uniqueEntities = output.1
            words = output.2
        }
    }

    private func retokenize(for mode: BigBangGranularity) {
        analysisTask?.cancel()
        analysisGeneration &+= 1
        dictionaryTask?.cancel()
        dictionaryGeneration &+= 1
        tokenizedGranularity = mode
        selected.removeAll()
        selectionAnchor = nil
        dictionaryEntry = nil
        dictionaryTerm = nil
        pillFrames.rects.removeAll()

        let mine = analysisGeneration
        let text = tokenizedSource
        let currentEntities = entities
        let includePinyin = hasCJK && mode != .sentence
        analysisTask = Task {
            let tokens = await Task.detached(priority: .userInitiated) {
                BigBang.words(
                    in: text, granularity: mode, entities: currentEntities,
                    includePinyin: includePinyin)
            }.value
            guard !Task.isCancelled, mine == analysisGeneration else { return }
            words = tokens
        }
    }

    private func scheduleDictionaryLookup(for raw: String) {
        let term = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard BigBang.isDictionaryCandidate(term) else {
            dictionaryTask?.cancel()
            dictionaryGeneration &+= 1
            dictionaryEntry = nil
            dictionaryTerm = nil
            return
        }
        guard term != dictionaryTerm else { return }
        dictionaryTask?.cancel()
        dictionaryGeneration &+= 1
        let mine = dictionaryGeneration
        dictionaryTask = Task {
            try? await Task.sleep(for: Self.dictionaryDebounce)
            guard !Task.isCancelled, mine == dictionaryGeneration else { return }
            let entry = await Task.detached(priority: .userInitiated) {
                DictionaryService.entry(for: term)
            }.value
            guard !Task.isCancelled, mine == dictionaryGeneration else { return }
            dictionaryEntry = entry
            dictionaryTerm = term
        }
    }

    private func clearSelection() {
        selected.removeAll()
        selectionAnchor = nil
    }

    private func toggle(_ index: Int) {
        let extending = NSEvent.modifierFlags.contains(.shift)
        selected = BigBang.togglingSelection(
            selected, tapped: index, anchor: selectionAnchor, extending: extending)
        selectionAnchor = index
    }

    private func translateSingle(_ index: Int) {
        selected = [index]
        selectionAnchor = index
        translateSelection()
    }

    private func hitPill(at point: CGPoint) -> Int? {
        pillFrames.rects.first { $0.value.contains(point) }?.key
    }

    private func footer(selectedText: String, matchedEntity: BigBangEntity?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    translateSelection()
                } label: {
                    HStack(spacing: 6) {
                        if loading { ProgressView().controlSize(.small) }
                        Text(loading ? "Translating…" : "Translate Selected")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(
                        Capsule().fill(
                            LinearGradient(
                                colors: [
                                    Color.blue.opacity(loading ? 0.5 : 0.9),
                                    Color.cyan.opacity(loading ? 0.35 : 0.7),
                                ],
                                startPoint: .top, endPoint: .bottom)))
                    .foregroundStyle(Color.white)
                    .shadow(color: Color.blue.opacity(loading ? 0 : 0.3), radius: 8, y: 2)
                }
                .buttonStyle(.plain)
                .disabled(loading || selected.isEmpty)
                .opacity(selected.isEmpty ? 0.5 : 1)
                if !selected.isEmpty {
                    quickActions(selectedText: selectedText, matchedEntity: matchedEntity)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(selectedDescription)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                        if copied {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(.green)
                            Text("Copied")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !selectedText.isEmpty {
                        Text(selectedText)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(Theme.Colors.textPrimary.opacity(0.8))
                            .lineLimit(2)
                            .textSelection(.enabled)
                    }
                }
                Spacer()
            }
            if let error {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(.orange)
            }
            if translation != nil || dictionaryEntry != nil {
                resultCard
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private func quickActions(selectedText: String, matchedEntity: BigBangEntity?) -> some View {
        HStack(spacing: 4) {
            if let matchedEntity, matchedEntity.kind.showsQuickAction, let onOpenEntity {
                BigBangQuickActionButton(
                    symbol: matchedEntity.kind.symbol,
                    label: matchedEntity.kind.actionLabel,
                    tint: matchedEntity.kind.tintColor
                ) {
                    onOpenEntity(matchedEntity)
                }
            }
            BigBangQuickActionButton(symbol: "doc.on.doc", label: "Copy Selected") {
                copyToPasteboard(selectedText)
            }
            if let onSearchWeb {
                BigBangQuickActionButton(symbol: "magnifyingglass", label: "Search Web") {
                    onSearchWeb(selectedText)
                }
            }
            if let onAddReminder {
                BigBangQuickActionButton(symbol: "checklist.badge.plus", label: "Add Reminder") {
                    onAddReminder(selectedText)
                }
            }
            if let onAskAI {
                BigBangQuickActionButton(symbol: "sparkles", label: "Ask Quick AI") {
                    onAskAI(selectedText)
                }
            }
        }
    }

    private var resultCard: some View {
        let maxHeight: CGFloat = (translation != nil && dictionaryEntry != nil) ? 210 : 170
        return ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                if let translation {
                    translationSection(translation)
                }
                if translation != nil && dictionaryEntry != nil {
                    Divider().overlay(Theme.Colors.separator)
                }
                if let dictionaryEntry {
                    BigBangDictionarySection(
                        entry: dictionaryEntry,
                        onCopy: { copyToPasteboard($0) },
                        onOpenInDictionary: onOpenInDictionary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: maxHeight)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.Colors.controlSurface))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Theme.Colors.separator, lineWidth: 1)
        }
    }

    private func translationSection(_ translation: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(translation)
                .font(.system(size: 16))
                .foregroundStyle(Theme.Colors.textPrimary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 10) {
                if let ipa, !ipa.isEmpty {
                    Text(ipa)
                        .font(.system(size: 13, design: .serif))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                if let speech, let spoken = translatedSource {
                    Button {
                        speech.speak(spoken, language: TextTranslator.sourceLanguage(of: spoken))
                    } label: {
                        Image(systemName: "speaker.wave.2")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "Speak source text"))
                    .accessibilityLabel(String(localized: "Speak source text"))
                }
            }
        }
        .overlay(alignment: .topTrailing) {
            if resultHovered {
                Button {
                    copyToPasteboard(translation)
                } label: {
                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Theme.Colors.controlHover))
                }
                .buttonStyle(.plain)
                .help(String(localized: "Copy translation"))
                .accessibilityLabel(String(localized: "Copy translation"))
                .padding(6)
            }
        }
        .onHover { resultHovered = $0 }
    }

    private var selectedDescription: String {
        if selected.isEmpty {
            return String(localized: "Pick words to translate · ⌘↵")
        }
        return String(localized: "\(selected.count) words selected · ⌘↵ to translate")
    }

    private var selectedText: String {
        BigBang.join(words.filter { selected.contains($0.index) }, in: tokenizedSource)
    }

    private func translateSelection() {
        let text = selectedText
        guard !text.isEmpty else { return }
        translationTask?.cancel()
        translationGeneration &+= 1
        let mine = translationGeneration
        loading = true
        error = nil
        translationTask = Task {
            do {
                let result = try await TextTranslator.translateAuto(text)
                guard !Task.isCancelled, mine == translationGeneration else { return }
                translation = result
                translatedSource = text
                ipa = nil
                loading = false
                // The IPA is a network lookup, so it follows the translation rather than gating it.
                guard let phonetics, TextTranslator.isEnglishWord(text) else { return }
                let loadedIPA = await phonetics.phonetics(for: text)
                guard !Task.isCancelled, mine == translationGeneration else { return }
                ipa = loadedIPA
            } catch is CancellationError {
                guard mine == translationGeneration else { return }
                loading = false
            } catch {
                guard !Task.isCancelled, mine == translationGeneration else { return }
                self.error = error.localizedDescription
                loading = false
            }
        }
    }

    private func copyToPasteboard(_ text: String) {
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        copiedReset?.cancel()
        copiedReset = Task {
            try? await Task.sleep(for: .seconds(Theme.Duration.copyFeedback))
            guard !Task.isCancelled else { return }
            copied = false
        }
    }
}
