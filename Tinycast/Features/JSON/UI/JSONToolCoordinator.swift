import AppKit
import Observation
import SwiftUI
import UniformTypeIdentifiers

/// The JSON tool's window lifecycle and file/pasteboard bridge.
@MainActor
@Observable
final class JSONToolCoordinator {
    private unowned let core: AppCore
    @ObservationIgnored private lazy var window = AppWindowController(
        title: String(localized: "JSON Tool"), contentSize: JSONToolWindowView.initialSize,
        minimumSize: CGSize(width: 520, height: 360), resizable: true,
        activation: core.activationPolicy, alwaysOnTop: true)

    private(set) var windowSeedText = ""
    private(set) var windowSeedToken = UUID()
    @ObservationIgnored var currentText = ""
    @ObservationIgnored var onPaletteEscape: (() -> Bool)?

    init(core: AppCore) {
        self.core = core
    }

    func show(text: String) {
        windowSeedText = text
        windowSeedToken = UUID()
        window.show {
            ToolWindowChrome {
                JSONDetachedWindowContent(coordinator: self)
                    .environment(self.core.settings)
            }
        }
    }

    /// The ⋮ menu's detach: the standalone window continues from the palette's current text.
    func showDetached() {
        show(text: currentText)
    }

    func focusExisting() -> Bool {
        window.focus()
    }

    func copy(_ text: String) {
        Paster.copyPlainText(text)
    }

    func readPasteboard() -> String? {
        NSPasteboard.general.string(forType: .string)
    }

    func openFile() async -> String? {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .plainText]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return await Task.detached(priority: .userInitiated) {
            try? String(contentsOf: url, encoding: .utf8)
        }.value
    }

    func saveFile(_ text: String) async -> Bool {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "document.json"
        panel.canCreateDirectories = true
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        let saved = await Task.detached(priority: .userInitiated) {
            do {
                try text.write(to: url, atomically: true, encoding: .utf8)
                return true
            } catch {
                return false
            }
        }.value
        if !saved {
            showHUD(String(localized: "Couldn't save JSON file"), tone: .danger)
        }
        return saved
    }

    func showHUD(_ message: String, tone: DialogTone = .success) {
        core.showMessage(message, tone: tone)
    }

    func isPaletteEvent(_ event: NSEvent) -> Bool {
        event.window is PalettePanel
    }

    func handlePaletteEscape() {
        if onPaletteEscape?() == true { return }
        closePanel()
    }

    /// Escape from the palette mode: pop back to the launcher (or hide), like the web tool.
    func closePanel() {
        if !core.palette.pop() { core.paletteCoordinator.hidePalette() }
        core.windowController.reposition()
    }
}

private struct JSONDetachedWindowContent: View {
    let coordinator: JSONToolCoordinator

    var body: some View {
        JSONToolWindowView(
            coordinator: coordinator,
            initialText: coordinator.windowSeedText,
            seedToken: coordinator.windowSeedToken,
            isDetached: true)
    }
}
