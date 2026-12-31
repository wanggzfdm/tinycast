import AppKit
import SwiftUI

extension BigBangEntity.Kind {
    var symbol: String {
        switch self {
        case .url: "link"
        case .email: "envelope"
        case .phone: "phone"
        case .date: "calendar.badge.plus"
        case .address, .place: "map"
        case .person: "person"
        case .organization: "building.2"
        }
    }

    var tintColor: Color {
        switch self {
        case .url: .blue
        case .email: .indigo
        case .phone: .green
        case .date: .orange
        case .address, .place: .teal
        case .person: .purple
        case .organization: .pink
        }
    }

    var actionLabel: LocalizedStringResource {
        switch self {
        case .url: "Open link"
        case .email: "Send email"
        case .phone: "Call number"
        case .date: "Create calendar event"
        case .address, .place: "Open in Maps"
        case .person, .organization: "Search Web"
        }
    }

    var showsQuickAction: Bool {
        switch self {
        case .person, .organization: false
        case .url, .email, .phone, .date, .address, .place: true
        }
    }
}

struct BigBangGranularityPicker: View {
    @Binding var selection: BigBangGranularity

    var body: some View {
        HStack(spacing: 2) {
            ForEach(BigBangGranularity.allCases, id: \.self) { mode in
                let active = selection == mode
                Button {
                    selection = mode
                } label: {
                    Text(label(for: mode))
                        .font(.system(size: 11, weight: active ? .semibold : .regular))
                        .foregroundStyle(
                            active ? Theme.Colors.textPrimary : Theme.Colors.textSecondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule().fill(active ? Theme.Colors.controlHover : .clear))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .background(Capsule().fill(Theme.Colors.controlSurface))
        .overlay(Capsule().strokeBorder(Theme.Colors.border, lineWidth: 1))
    }

    private func label(for mode: BigBangGranularity) -> LocalizedStringResource {
        switch mode {
        case .word: "Word"
        case .character: "Char"
        case .sentence: "Sentence"
        }
    }
}

struct BigBangEntityBar: View {
    let entities: [BigBangEntity]
    let onSelect: (BigBangEntity) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(entities) { entity in
                    BigBangEntityChip(entity: entity) { onSelect(entity) }
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 7)
        }
    }
}

private struct BigBangEntityChip: View {
    let entity: BigBangEntity
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: entity.kind.symbol)
                    .font(.system(size: 10, weight: .semibold))
                Text(entity.text)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .foregroundStyle(entity.kind.tintColor)
            .padding(.horizontal, 8)
            .frame(height: 24)
            .frame(maxWidth: 220)
            .background(
                Capsule().fill(entity.kind.tintColor.opacity(hovered ? 0.22 : 0.12)))
            .overlay(
                Capsule().strokeBorder(
                    entity.kind.tintColor.opacity(hovered ? 0.55 : 0.32), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(entity.kind.actionLabel.resolved())
        .accessibilityLabel(entity.kind.actionLabel.resolved())
        .onHover { hovered = $0 }
    }
}

struct BigBangQuickActionButton: View {
    let symbol: String
    let label: LocalizedStringResource
    var tint: Color?
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(iconColor)
                .frame(width: 28, height: 28)
                .background(Circle().fill(fillColor))
                .overlay(Circle().strokeBorder(strokeColor, lineWidth: 1))
        }
        .buttonStyle(.plain)
        .help(label.resolved())
        .accessibilityLabel(label.resolved())
        .onHover { hovered = $0 }
    }

    private var iconColor: Color {
        if let tint { return tint }
        return hovered ? Theme.Colors.textPrimary : Theme.Colors.textSecondary
    }

    private var fillColor: Color {
        if let tint { return tint.opacity(hovered ? 0.24 : 0.14) }
        return hovered ? Theme.Colors.controlHover : Theme.Colors.controlSurface
    }

    private var strokeColor: Color {
        if let tint { return tint.opacity(hovered ? 0.55 : 0.35) }
        return Theme.Colors.border
    }
}

/// One pickable word; Equatable, so a selection change redraws only the pills it touched.
struct BigBangPill: View, @MainActor Equatable {
    let word: BigBangWord
    let isSelected: Bool
    let showPinyin: Bool
    let isSentence: Bool
    let onTap: () -> Void
    let onDoubleTap: () -> Void

    @State private var hovered = false

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.word == rhs.word && lhs.isSelected == rhs.isSelected
            && lhs.showPinyin == rhs.showPinyin && lhs.isSentence == rhs.isSentence
    }

    private var visiblePinyin: String? {
        guard showPinyin, !isSentence, let pinyin = word.pinyin, !pinyin.isEmpty else { return nil }
        return pinyin
    }

    private var shape: RoundedRectangle {
        let radius: CGFloat = (isSentence || visiblePinyin != nil) ? 12 : 18
        return RoundedRectangle(cornerRadius: radius, style: .continuous)
    }

    var body: some View {
        VStack(spacing: 1) {
            if let visiblePinyin {
                Text(visiblePinyin)
                    .font(.system(size: 10, weight: .regular, design: .rounded))
                    .foregroundStyle(
                        isSelected ? Color.white.opacity(0.85) : Theme.Colors.textTertiary)
                    .lineLimit(1)
            }
            Text(word.text)
                // One weight for both states: a bolder pick would widen and reflow every pill.
                .font(.system(size: 15, weight: .medium, design: .rounded))
                .foregroundStyle(
                    isSelected
                        ? Color.white
                        : Theme.Colors.textPrimary.opacity(hovered ? 0.92 : 0.78))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: isSentence)
        }
        .padding(.horizontal, isSentence ? 14 : 13)
        .padding(.vertical, visiblePinyin != nil ? 5 : 8)
        .background(shape.fill(backgroundStyle))
        .overlay(shape.strokeBorder(borderColor, lineWidth: 1))
        .contentShape(shape)
        .onHover { hovered = $0 }
        // One recognizer: a paired double-tap one would hold every click a double-click interval.
        .onTapGesture {
            if NSApp.currentEvent?.clickCount == 2 { onDoubleTap() } else { onTap() }
        }
    }

    private var backgroundStyle: AnyShapeStyle {
        if isSelected {
            return AnyShapeStyle(fillGradient)
        }
        if let kind = word.entityKind {
            return AnyShapeStyle(kind.tintColor.opacity(hovered ? 0.22 : 0.13))
        }
        return AnyShapeStyle(hovered ? Theme.Colors.controlHover : Theme.Colors.controlSurface)
    }

    private var borderColor: Color {
        if isSelected { return Color.cyan.opacity(0.6) }
        if let kind = word.entityKind { return kind.tintColor.opacity(hovered ? 0.55 : 0.35) }
        return Theme.Colors.border
    }

    private var fillGradient: LinearGradient {
        LinearGradient(
            colors: [Color.blue.opacity(0.9), Color.cyan.opacity(0.7)],
            startPoint: .top, endPoint: .bottom)
    }
}

struct BigBangDictionarySection: View {
    let entry: DictionaryEntry
    let onCopy: (String) -> Void
    let onOpenInDictionary: ((String) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "book.closed")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.Colors.textSecondary)
                Text("Dictionary")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer()
                if let onOpenInDictionary {
                    iconButton(symbol: "arrow.up.forward.app", label: "Open in Dictionary") {
                        onOpenInDictionary(entry.term)
                    }
                }
                iconButton(symbol: "doc.on.doc", label: "Copy definition") {
                    onCopy(entry.text)
                }
            }
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(entry.blocks.indices, id: \.self) { index in
                    BigBangDictionaryBlockView(block: entry.blocks[index], leadsPage: index == 0)
                }
            }
            .textSelection(.enabled)
        }
    }

    private func iconButton(
        symbol: String, label: LocalizedStringResource, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Theme.Colors.controlHover.opacity(0.6)))
        }
        .buttonStyle(.plain)
        .help(label.resolved())
        .accessibilityLabel(label.resolved())
    }
}

private struct BigBangDictionaryBlockView: View {
    let block: DictionaryEntry.Block
    let leadsPage: Bool

    var body: some View {
        switch block {
        case .headword(let word, let homograph, let pronunciation):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(word)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(Theme.Colors.textPrimary)
                    if let homograph {
                        Text(homograph)
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(Theme.Colors.textSecondary)
                            .baselineOffset(4)
                    }
                }
                if let pronunciation {
                    Text(verbatim: "| \(pronunciation) |")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.Colors.textSecondary)
                }
            }
            .padding(.top, leadsPage ? 0 : 8)
        case .partOfSpeech(let runs):
            Text(runs.bigBangAttributed(base: Theme.Colors.textSecondary))
                .font(.system(size: 12))
                .padding(.top, 2)
        case .sense(let number, let runs):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if let number {
                    Text(number)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.Colors.textSecondary)
                        .frame(minWidth: 14, alignment: .trailing)
                }
                Text(runs.bigBangAttributed())
                    .font(.system(size: 12.5))
            }
        case .subsense(let runs):
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(verbatim: "•")
                    .foregroundStyle(Theme.Colors.textTertiary)
                Text(runs.bigBangAttributed())
            }
            .font(.system(size: 12.5))
            .padding(.leading, 18)
        case .note(let runs):
            Text(runs.bigBangAttributed(base: Theme.Colors.textSecondary))
                .font(.system(size: 12))
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Theme.Colors.cardFill))
                .padding(.leading, 18)
        case .section(let title):
            Text(title)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.Colors.textTertiary)
                .padding(.top, 6)
        case .phrase(let runs):
            Text(runs.bigBangAttributed())
                .font(.system(size: 12.5))
                .padding(.top, 2)
        case .paragraph(let runs):
            Text(runs.bigBangAttributed())
                .font(.system(size: 12.5))
                .padding(.leading, 14)
        }
    }
}

extension [DictionaryEntry.Run] {
    fileprivate func bigBangAttributed(base: Color = Theme.Colors.textPrimary) -> AttributedString {
        reduce(into: AttributedString()) { result, run in
            var piece = AttributedString(run.text)
            piece.foregroundColor = base
            switch run.style {
            case .plain: break
            case .example:
                piece.inlinePresentationIntent = .emphasized
                piece.foregroundColor = Theme.Colors.textSecondary
            case .label:
                piece.foregroundColor = Theme.Colors.textSecondary
            case .strong:
                piece.inlinePresentationIntent = .stronglyEmphasized
                piece.foregroundColor = Theme.Colors.textPrimary
            case .italic:
                piece.inlinePresentationIntent = .emphasized
            }
            result.append(piece)
        }
    }
}

/// A wrap-around row: pills flow left to right and break to the next line at the edge.
struct WordFlowLayout: Layout {
    var spacing: CGFloat = 8

    /// Measured once per pass, so sizing and placement never measure every pill twice.
    struct Cache {
        var sizes: [CGSize]
    }

    func makeCache(subviews: Subviews) -> Cache {
        Cache(sizes: subviews.map { $0.sizeThatFits(.unspecified) })
    }

    func updateCache(_ cache: inout Cache, subviews: Subviews) {
        cache.sizes = subviews.map { $0.sizeThatFits(.unspecified) }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache) -> CGSize {
        let width = proposal.width ?? 320
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for size in cache.sizes {
            if x + size.width > width, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(
        in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Cache
    ) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for (subview, size) in zip(subviews, cache.sizes) {
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: .unspecified)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

/// Each pill's frame in the shared coordinate space, for the drag hit-test. Not observable.
@MainActor
final class PillFrameIndex {
    var rects: [Int: CGRect] = [:]
}
