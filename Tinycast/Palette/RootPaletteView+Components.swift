import SwiftUI

/// The palette's in-window menus. One optional of these is the whole "only one is open" invariant.
enum OpenMenu: Equatable {
    case actions
    case extensionAccessory
    case argumentOptions
    case inputOptions(MenuPanelCorner)
    case app
    case clipboardFilter
    case tool
    case fileSearchFilter
    case emojiCategory
    case aiModel
    case aiReasoning
    case aiAttachments
}

/// Reads visibility in its own body, so a summon never re-renders the palette's.
struct PaletteHideObserver: ViewModifier {
    @Environment(PaletteState.self) private var vm
    let onHide: () -> Void

    func body(content: Content) -> some View {
        content.onChange(of: vm.isVisible) { _, visible in
            if !visible { onHide() }
        }
    }
}

/// Its own modifier: the palette's body is already at the type-checker's limit.
struct SearchFieldHiding: ViewModifier {
    let hidden: Bool
    let apply: (Bool) -> Void

    func body(content: Content) -> some View {
        content.onChange(of: hidden) { _, hidden in apply(hidden) }
    }
}

/// The footer's menu circle; hover lives here, so a sweep never re-renders the body.
struct MenuCircleButton: View {
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.metrics) private var metrics

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Capsule().frame(width: 14, height: 1.5)
                Capsule().frame(width: 8, height: 1.5)
            }
            .foregroundStyle(Theme.Colors.textSecondary)
            .frame(width: metrics.size.menuButton, height: metrics.size.menuButton)
            .background(Circle().fill(hovered ? Theme.Colors.rowHover : Color.clear))
            .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .frosted(in: Circle())
    }
}

struct ClearSearchButton: View {
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark.circle.fill")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(hovered ? Theme.Colors.textSecondary : Theme.Colors.textTertiary)
                .frame(width: 22, height: 22)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: Theme.Duration.hover), value: hovered)
        .help(String(localized: "Clear search"))
        .accessibilityLabel(String(localized: "Clear search"))
    }
}

/// Hover state lives here, so lighting the chevron never re-renders the header around it.
struct HeaderBackButton: View {
    let help: String
    let action: () -> Void
    @State private var hovered = false
    @Environment(\.metrics) private var metrics

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left")
                .font(metrics.typography.headerIcon)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(hovered ? Theme.Colors.textPrimary : Theme.Colors.textSecondary)
                .frame(width: metrics.size.headerIconSlot)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: Theme.Duration.hover), value: hovered)
        .help(help)
    }
}

/// ⌘V into the empty search field lands on a placeholder chip instead of typed text, like ZTools.
/// A local monitor, not a gesture: the field editor paste command would otherwise win the event.
struct PasteToChipInterceptor: ViewModifier {
    /// Fresh reads, not captured values: the ViewModifier struct is rebuilt every render.
    let state: () -> (query: String, isComposing: Bool)
    let ownsWindow: (NSWindow?) -> Bool
    let adopt: (String) -> Void

    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
                    interceptPaste(event)
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }

    private func interceptPaste(_ event: NSEvent) -> NSEvent? {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        guard modifiers == .command,
            event.charactersIgnoringModifiers?.lowercased() == "v",
            // Only our own window's field: settings and extension forms paste normally.
            ownsWindow(event.window),
            let editor = event.window?.firstResponder as? NSTextView, editor.isFieldEditor
        else { return event }
        let (query, isComposing) = state()
        // Text being typed or composed stays a normal paste; an empty field becomes a chip.
        guard query.isEmpty, !isComposing,
            let text = NSPasteboard.general.string(forType: .string),
            !text.isEmpty
        else { return event }
        adopt(text)
        return nil
    }
}

/// A clipboard copy waiting as a placeholder chip inside the search field: shown instead of
/// the prompt, clicked to adopt the text as typed, with a small dismiss control on hover.
struct PastedTextChip: View {
    let text: String
    /// The copy names a file nothing on disk has: say so where the text sits, not with silence.
    var missing = false
    let action: () -> Void
    let onDismiss: () -> Void

    @State private var hovered = false
    @Environment(\.metrics) private var metrics

    /// Mid-truncation like ZTools: head and tail with an ellipsis, so a long copy stays readable.
    private var truncated: String {
        let maxLength = 30
        guard text.count > maxLength else { return text }
        let head = text.prefix(15)
        let tail = text.suffix(10)
        return "\(head)...\(tail)"
    }

    var body: some View {
        HStack(spacing: Theme.Spacing.sm) {
            Image(systemName: hovered ? "xmark.circle.fill" : "doc.on.clipboard")
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(hovered ? Theme.Colors.textSecondary : Theme.Colors.textTertiary)
                .onTapGesture(perform: onDismiss)
            Text(truncated)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.Colors.textPrimary)
                .lineLimit(1)
            if missing {
                Text(String(localized: "Path Not Found"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Theme.Colors.destructive)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Theme.Colors.destructive.opacity(0.16)))
                    .lineLimit(1)
                    .allowsHitTesting(false)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Capsule().fill(Theme.Colors.controlSurface))
        .overlay(Capsule().strokeBorder(Theme.Colors.border, lineWidth: 1))
        .contentShape(Capsule())
        .onTapGesture(perform: action)
        .onHover { hovered = $0 }
        .animation(.easeOut(duration: Theme.Duration.hover), value: hovered)
    }
}
