import AppKit
import SwiftUI

/// The JSON tool mounted inside the palette with window-scoped Escape handling.
@MainActor
struct JSONToolScreen {
    let coordinator: JSONToolCoordinator
    let initialText: String
    let vm: PaletteState
}

extension JSONToolScreen: PaletteScreen {
    struct Row: Identifiable {
        let id = UUID()
    }

    var rows: [Row] { [] }
    var primaryActionTitle: String { "" }
    var hidesSearchField: Bool { true }
    var toolTitle: String? { String(localized: "JSON Tool") }
    var toolIcon: String? { "curlybraces" }
    var actsWithoutRows: Bool { false }
    var landingSelection: Int { 0 }

    func hasPrimaryAction(at selection: Int) -> Bool { false }
    func isPrimaryActionEnabled(at selection: Int) -> Bool { false }
    func hasActions(at selection: Int) -> Bool { false }
    func ownsVerticalKeys(at selection: Int) -> Bool { true }
    func tabTarget(from selection: Int, backwards: Bool) -> Int? { nil }
    func tab(at selection: Int, backwards: Bool) -> Bool { false }
    func actions(at selection: Int) -> PopoverMenuContent? { nil }
    func activate(at selection: Int) {}
    func secondary(at selection: Int) -> Bool { false }
    func tertiary(at selection: Int) -> Bool { false }
    func pasteKeepingWindowOpen(at selection: Int) -> Bool { false }
    func perform(_ shortcut: PaletteShortcut, at selection: Int) -> Bool { false }
    func move(_ delta: Int, axis: PaletteAxis, from selection: Int) -> Int? { nil }

    func headerAccessory(
        at selection: Int, focus: FocusState<String?>.Binding
    ) -> PaletteHeaderAccessory? {
        nil
    }

    @ViewBuilder
    func body(selection: Int, scroll: ScrollIntent) -> AnyView {
        AnyView(
            JSONToolWindowView(
                coordinator: coordinator,
                initialText: vm.jsonToolText,
                seedToken: vm.jsonToolSeedToken,
                isDetached: false)
                .id(vm.jsonToolSeedToken)
                .modifier(JSONPaletteEscapeMonitor(coordinator: coordinator))
        )
    }
}

private struct JSONPaletteEscapeMonitor: ViewModifier {
    let coordinator: JSONToolCoordinator
    @State private var monitor: Any?

    func body(content: Content) -> some View {
        content
            .onAppear {
                guard monitor == nil else { return }
                monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { event in
                    guard event.keyCode == 53, coordinator.isPaletteEvent(event) else { return event }
                    coordinator.handlePaletteEscape()
                    return nil
                }
            }
            .onDisappear {
                if let monitor { NSEvent.removeMonitor(monitor) }
                monitor = nil
            }
    }
}
