import AppKit
import SwiftUI

/// Big Bang's true glass window: transparent body lets system glass sample the desktop.
struct BigBangWindowContent: View {
    let coordinator: BigBangCoordinator

    var body: some View {
        BigBangScreen(
            source: coordinator.source,
            phonetics: coordinator.phonetics,
            speech: coordinator.speech,
            onSearchWeb: { coordinator.searchWeb($0) },
            onAddReminder: { coordinator.addReminder($0) },
            onAskAI: coordinator.aiEnabled ? { coordinator.askAI($0) } : nil,
            onOpenEntity: { coordinator.performEntityAction($0) },
            onOpenInDictionary: { coordinator.openInDictionary($0) },
            onClose: { coordinator.close() })
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(GlassEffectView(cornerRadius: 0) { EmptyView() }.ignoresSafeArea())
    }
}

/// Marks Big Bang's window as glass-backed so the glass samples the desktop behind it.
@MainActor
final class BigBangWindowChrome: WindowChrome {
    func install(in window: NSWindow) {
        window.isOpaque = false
        window.backgroundColor = .clear
    }
}
