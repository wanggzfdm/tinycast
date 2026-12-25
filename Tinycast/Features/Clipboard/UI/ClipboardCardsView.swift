import SwiftUI

/// The horizontal Cards layout: one row of cards, selected one centred.
struct ClipboardCardsView: View {
    @Environment(\.metrics) private var metrics
    let results: [ClipboardItem]
    let selectedID: ClipboardItem.ID?
    let onSelect: (ClipboardItem) -> Void
    let onActivate: () -> Void
    let onActions: (ClipboardItem) -> Void
    let onPin: (ClipboardItem) -> Void
    let onCopy: (ClipboardItem) -> Void
    let onCopyText: (ClipboardItem) -> Void
    let onDragPayload: (ClipboardItem) -> ClipDragPayload?
    let onDragDropped: () -> Void
    @Environment(ClipboardStore.self) private var store

    private struct CardEntry: Identifiable {
        let item: ClipboardItem
        let slot: Character?
        var id: ClipboardItem.ID { item.id }
    }

    private var entries: [CardEntry] {
        var pinnedSlot = 0
        return results.map { item in
            let slot = item.isPinned ? FavoriteSlots.digit(at: pinnedSlot) : nil
            if item.isPinned { pinnedSlot += 1 }
            return CardEntry(item: item, slot: slot)
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: metrics.spacing.md) {
                    ForEach(entries) { entry in
                        ClipboardCard(
                            item: entry.item,
                            selected: entry.item.id == selectedID,
                            imageURL: store.imageURL(for: entry.item),
                            ownsImage: store.ownsImage(of: entry.item),
                            slot: entry.slot,
                            onSelect: { onSelect(entry.item) },
                            onActivate: onActivate,
                            onActions: { onActions(entry.item) },
                            onPin: { onPin(entry.item) },
                            onCopy: { onCopy(entry.item) },
                            onCopyText: entry.item.offersTextExtraction
                                ? { onCopyText(entry.item) } : nil,
                            onDragPayload: { onDragPayload(entry.item) },
                            onDragDropped: onDragDropped)
                        .id(entry.item.id)
                    }
                }
                .padding(.horizontal, metrics.spacing.md)
                .padding(.vertical, metrics.spacing.md)
                .hideNativeScrollers()
            }
            .edgeDissolve()
            .thinScrollbar()
            .onChange(of: selectedID) { _, newID in
                guard let newID else { return }
                withAnimation(.snappy) { proxy.scrollTo(newID, anchor: .center) }
            }
            .onAppear {
                if let selectedID { proxy.scrollTo(selectedID, anchor: .center) }
            }
        }
    }
}
