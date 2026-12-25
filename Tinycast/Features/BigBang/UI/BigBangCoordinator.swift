import AppKit
import Observation
import SwiftUI

/// The Big Bang surface's window lifecycle: one floating window, re-seeded in place.
@MainActor
@Observable
final class BigBangCoordinator {
    private unowned let core: AppCore
    private(set) var source = ""
    @ObservationIgnored private lazy var window = AppWindowController(
        title: String(localized: "Split Words & Translate"),
        contentSize: CGSize(width: 720, height: 520),
        minimumSize: CGSize(width: 480, height: 360), resizable: true,
        activation: core.activationPolicy, alwaysOnTop: true, transparentBody: true)

    init(core: AppCore) {
        self.core = core
    }

    /// Opens with the given source text; a second open updates the live window in place.
    func open(text: String) {
        source = text
        window.show(chrome: BigBangWindowChrome()) {
            BigBangWindowContent(coordinator: self)
        }
    }

    var phonetics: PhoneticsStore { core.phoneticsStore }
    var speech: SpeechSpeaker { core.speechSpeaker }
    var aiEnabled: Bool { core.settings.aiEnabled }

    func searchWeb(_ query: String) {
        guard let url = BigBang.searchURL(for: query) else { return }
        AppLauncher.open(url)
    }

    func addReminder(_ text: String) {
        core.addReminder(text: text)
    }

    func askAI(_ text: String) {
        guard core.settings.aiEnabled else { return }
        window.close()
        core.quickAICoordinator.ask(text)
    }

    func close() {
        window.close()
    }
}
