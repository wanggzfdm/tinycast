import AppKit
import SwiftUI

/// One item in the horizontal Cards layout: header, content and a type footer.
struct ClipboardCard: View {
    @Environment(\.metrics) private var metrics
    @Environment(PaletteState.self) private var palette
    let item: ClipboardItem
    let selected: Bool
    let imageURL: URL?
    let ownsImage: Bool
    let slot: Character?
    let onSelect: () -> Void
    let onActivate: () -> Void
    let onActions: () -> Void
    let onPin: () -> Void
    let onCopy: () -> Void
    let onCopyText: (() -> Void)?
    /// Nil when the entry has nothing left to hand over, reported rather than dragged.
    let onDragPayload: () -> ClipDragPayload?
    let onDragDropped: () -> Void
    @State private var hovered = false
    @State private var details = CardDetails()

    private struct CardDetails: Equatable, Sendable {
        var pixelSize: CGSize?
        var fileBytes: Int?
        var parentFolder: String?
    }

    private var fill: Color {
        if selected { return Theme.Colors.selection }
        if hovered { return Theme.Colors.rowHover }
        return .clear
    }

    var body: some View {
        IconCache.observeStyle()
        return VStack(alignment: .leading, spacing: metrics.spacing.sm) {
            header
            bodyContent
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            footer
        }
        .padding(metrics.spacing.md)
        .frame(width: 220, height: 240, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: metrics.radius.card, style: .continuous)
                .fill(fill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: metrics.radius.card, style: .continuous)
                .strokeBorder(
                    selected ? Color.accentColor : Theme.Colors.cardStroke, lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            if hovered {
                hoverActions
                    .padding(metrics.spacing.sm)
                    .transition(.opacity)
            }
        }
        .contentShape(Rectangle())
        .onRightClick { onActions() }
        .onRowClick(
            select: onSelect,
            activate: {
                onSelect()
                onActivate()
            },
            drag: RowDrag(item: { onDragPayload()?.dragItem }, dropped: onDragDropped))
        .armedHover($hovered)
        .task(id: item.id) {
            await loadDetails()
        }
    }

    private var header: some View {
        HStack(spacing: metrics.spacing.xs) {
            if let source = sourceInfo {
                if let icon = source.icon {
                    Image(nsImage: icon)
                        .resizable()
                        .frame(width: 14, height: 14)
                }
                Text(source.name)
                    .font(metrics.typography.chip)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            } else {
                Text("Clipboard")
                    .font(metrics.typography.chip)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let slot, palette.commandHeld {
                HStack(spacing: metrics.spacing.xxs) {
                    KeyCapChip(text: "⌘", style: .outline)
                    KeyCapChip(text: String(slot), style: .outline)
                }
            } else {
                if item.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text(Self.timeFormatter.string(from: item.createdAt))
                    .font(metrics.typography.chip)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var hoverActions: some View {
        HStack(spacing: 2) {
            CardActionButton(symbol: "doc.on.doc", label: "Copy", action: onCopy)
            CardActionButton(
                symbol: item.isPinned ? "pin.slash" : "pin",
                label: item.isPinned ? "Unpin" : "Pin",
                action: onPin)
            if let onCopyText {
                CardActionButton(symbol: "text.viewfinder", label: "Extract Text", action: onCopyText)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 3)
        .background(Capsule().fill(.regularMaterial))
        .overlay(Capsule().strokeBorder(Theme.Colors.border, lineWidth: 1))
    }

    @ViewBuilder
    private var bodyContent: some View {
        switch item.kind {
        case .text:
            if let color = item.colorValue {
                ColorSwatch(color: color)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text(previewText)
                    .font(metrics.typography.menuRow)
                    .lineLimit(8)
                    .truncationMode(.tail)
            }
        case .image:
            AsyncThumbnail(url: imageURL, maxPixel: 440, source: .image(derived: ownsImage)) { image in
                image
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipShape(
                        RoundedRectangle(cornerRadius: metrics.radius.thumbnail, style: .continuous))
            } placeholder: {
                Image(systemName: "photo")
                    .font(.system(.largeTitle))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tertiary)
            }
        case .file:
            fileContent
        }
    }

    private var fileContent: some View {
        VStack(alignment: .leading, spacing: metrics.spacing.sm) {
            if let fileURL {
                AsyncThumbnail(url: fileURL, maxPixel: 240, source: .file) { image in
                    image
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 90)
                        .clipShape(
                            RoundedRectangle(cornerRadius: metrics.radius.thumbnail, style: .continuous))
                } placeholder: {
                    Image(nsImage: IconCache.symbolIcon(named: fileKind.systemImage))
                        .resizable()
                        .frame(width: 44, height: 44)
                }
            }
            Text(fileName)
                .font(metrics.typography.menuRow)
                .lineLimit(2)
                .truncationMode(.middle)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var footer: some View {
        HStack(spacing: metrics.spacing.sm) {
            Text(typeTitle)
                .font(metrics.typography.chip)
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(typeMeta)
                .font(metrics.typography.chip)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var previewText: String {
        String((item.text ?? "").prefix(600)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var fileURL: URL? {
        item.filePath.map { URL(filePath: $0, directoryHint: .inferFromPath) }
    }

    private var fileKind: ClipboardFileKind {
        item.filePath.map { ClipboardFileKind.of(path: $0) } ?? .other
    }

    private var fileName: String {
        item.filePath.map {
            URL(filePath: $0, directoryHint: .inferFromPath).lastPathComponent
        } ?? String(localized: "File")
    }

    private var sourceInfo: (name: String, icon: NSImage?)? {
        guard let bundleID = item.sourceBundleID,
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID)
        else { return nil }
        return (
            url.deletingPathExtension().lastPathComponent,
            IconCache.icon(forFile: url.path)
        )
    }

    private var typeTitle: String {
        switch item.kind {
        case .text: return item.colorValue != nil ? String(localized: "Color") : String(localized: "Text")
        case .image: return String(localized: "Image")
        case .file: return fileKind.title
        }
    }

    private var typeMeta: String {
        switch item.kind {
        case .text:
            if item.colorValue != nil {
                return String((item.text ?? "").prefix(24))
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            guard let text = item.text else { return "" }
            return String(localized: "\(text.count) characters")
        case .image:
            var parts: [String] = []
            if let size = details.pixelSize {
                parts.append("\(Int(size.width))×\(Int(size.height))")
            }
            if let bytes = details.fileBytes {
                parts.append(Int64(bytes).formatted(.byteCount(style: .file)))
            }
            return parts.joined(separator: " · ")
        case .file:
            var parts: [String] = []
            if let bytes = details.fileBytes {
                parts.append(Int64(bytes).formatted(.byteCount(style: .file)))
            }
            if let parent = details.parentFolder, !parent.isEmpty {
                parts.append(parent)
            }
            return parts.joined(separator: " · ")
        }
    }

    private func loadDetails() async {
        let imageURL = imageURL
        let filePath = item.filePath
        guard imageURL != nil || filePath != nil else { return }
        let loaded = await Task.detached(priority: .userInitiated) {
            var next = CardDetails()
            if let imageURL {
                next.pixelSize = ImageThumbnail.pixelSize(of: imageURL)
                next.fileBytes = try? imageURL.resourceValues(forKeys: [.fileSizeKey]).fileSize
            }
            if let filePath {
                let url = URL(filePath: filePath, directoryHint: .inferFromPath)
                next.fileBytes = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
                next.parentFolder = url.deletingLastPathComponent().lastPathComponent
            }
            return next
        }.value
        guard !Task.isCancelled else { return }
        details = loaded
    }

    @MainActor private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }()
}

private struct CardActionButton: View {
    let symbol: String
    let label: LocalizedStringResource
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(hovered ? Theme.Colors.textPrimary : Theme.Colors.textSecondary)
                .frame(width: 22, height: 22)
                .background(
                    Circle().fill(hovered ? Theme.Colors.controlHover : .clear)
                )
        }
        .buttonStyle(.plain)
        .help(label.resolved())
        .accessibilityLabel(label.resolved())
        .onHover { hovered = $0 }
    }
}

/// ImageIO for a blob we hold; QuickLook for a referenced file, which may be any type.
private enum ThumbnailSource {
    case image(derived: Bool)
    case file

    func cached(_ url: URL, maxPixel: CGFloat) -> NSImage? {
        switch self {
        case .image: return ImageThumbnail.cached(url, maxPixel: maxPixel)
        case .file: return FilePreviewThumbnail.cached(url, maxPixel: maxPixel)
        }
    }

    func loadAsync(_ url: URL, maxPixel: CGFloat) async -> NSImage? {
        switch self {
        case .image(let derived):
            return await ImageThumbnail.loadAsync(
                url, maxPixel: maxPixel, copyingWith: derived ? ClipboardTextWorker.executable : nil)
        case .file: return await FilePreviewThumbnail.loadAsync(url, maxPixel: maxPixel)
        }
    }
}

/// A downsampled thumbnail, decoding misses off the main thread; mirrors ClipboardView's private one.
private struct AsyncThumbnail<Content: View, Placeholder: View>: View {
    let url: URL?
    let maxPixel: CGFloat
    var source: ThumbnailSource = .image(derived: false)
    @ViewBuilder let content: (Image) -> Content
    @ViewBuilder let placeholder: () -> Placeholder

    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                content(Image(nsImage: image))
            } else {
                placeholder()
            }
        }
        .task(id: url) {
            guard let url else {
                image = nil
                return
            }
            if let hit = source.cached(url, maxPixel: maxPixel) {
                image = hit
                return
            }
            image = nil
            image = await source.loadAsync(url, maxPixel: maxPixel)
        }
    }
}
