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

    func openInDictionary(_ term: String) {
        guard let url = BigBang.dictionaryURL(for: term) else { return }
        AppLauncher.open(url)
    }

    func performEntityAction(_ entity: BigBangEntity) {
        switch entity.kind {
        case .url, .email:
            if let url = entity.url { AppLauncher.open(url) }
        case .phone:
            if let url = BigBang.phoneURL(for: entity.phoneNumber ?? entity.text) {
                AppLauncher.open(url)
            }
        case .date:
            guard let start = entity.date else { return }
            let duration = entity.duration > 0 ? entity.duration : 3600
            let title = BigBang.eventTitle(for: entity, in: source)
            core.calendarCoordinator.createEvent(title: title, start: start, duration: duration)
        case .address, .place:
            if let url = BigBang.mapsURL(for: entity.text) { AppLauncher.open(url) }
        case .person, .organization:
            searchWeb(entity.text)
        }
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
