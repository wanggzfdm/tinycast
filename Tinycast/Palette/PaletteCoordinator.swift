import AppKit

enum PalettePresentation: Equatable {
    case collapsed
    case idle
    case expanded
}

/// Owns summoning the palette and nothing else; where and how big stays with the controller.
@MainActor
final class PaletteCoordinator {
    private let palette: PaletteState
    private let settings: AppSettings
    private let appIndex: AppIndex
    private let fileSearch: FileSearchSession
    private let menuSearch: MenuSearchSession
    private let windowSwitch: WindowSwitchSession
    private let windowController: PaletteWindowController
    @ObservationIgnored private var autofillPolicy: ClipboardAutofillPolicy
    @ObservationIgnored private var autofillTimer: Timer?
    /// Features whose launcher rows are read from outside Tinycast re-read them on each open.
    var onLauncherShown: (() -> Void)?
    /// Screens that snapshot other apps re-read them on every open, a restored one included.
    var onScreenOpening: ((PaletteMode) -> Void)?
    /// Reports whether the launcher currently leads with a card, which forces expanded height.
    var hasLeadingLauncherCard: (() -> Bool)?

    init(
        palette: PaletteState,
        settings: AppSettings,
        appIndex: AppIndex,
        fileSearch: FileSearchSession,
        menuSearch: MenuSearchSession,
        windowSwitch: WindowSwitchSession,
        windowController: PaletteWindowController
    ) {
        self.palette = palette
        self.settings = settings
        self.appIndex = appIndex
        self.fileSearch = fileSearch
        self.menuSearch = menuSearch
        self.windowSwitch = windowSwitch
        self.windowController = windowController
        autofillPolicy = ClipboardAutofillPolicy(lastConsumedChangeCount: NSPasteboard.general.changeCount)
        autofillTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.observePasteboardChange() }
        }
    }

    isolated deinit {
        autofillTimer?.invalidate()
    }

    // MARK: - Palette control

    var isVisible: Bool { windowController.isVisible }

    var panelFrame: CGRect? { windowController.visibleFrame }

    /// The palette's own view, for AppKit UI anchored to it — a sharing picker, say.
    var anchorView: NSView? { windowController.anchorView }

    /// The app an action acts on: the one displaced, else what a hotkey found frontmost.
    var targetApp: NSRunningApplication? {
        windowController.isVisible ? windowController.previousApp : FrontmostApp.current
    }

    /// The own window the palette covered, for anything acting on it after the palette hides.
    var previousOwnWindow: NSWindow? { windowController.previousOwnWindow }

    func isShowing(_ mode: PaletteMode) -> Bool {
        windowController.isVisible && palette.mode == mode
    }

    func togglePalette() {
        if isShowing(.launcher) {
            hidePalette()
        } else {
            showPalette(mode: .launcher, restoreAnyMode: true)
        }
    }

    /// A carried query always opens: it is new input, not the second press that would close.
    func togglePalette(mode: PaletteMode, seeding query: String? = nil) {
        if isShowing(mode), query == nil {
            hidePalette()
        } else {
            showPalette(mode: mode, seeding: query)
        }
    }

    /// The screen under becomes the back step; the launcher is the root and never has one.
    func navigate(to mode: PaletteMode) {
        if windowController.isVisible, palette.mode != mode, mode != .launcher {
            palette.push(mode: mode)
        } else {
            palette.prepare(mode: mode)
        }
    }

    /// Shows the palette, honoring Pop to Root Search. See docs/features/palette.md#state-flow.
    func showPalette(
        mode: PaletteMode, restoreAnyMode: Bool = false, seeding query: String? = nil
    ) {
        let preserved = windowController.consumePreservedState()
        let restoring = preserved && (restoreAnyMode || palette.mode == mode)
        // Resetting a screen the pop to root already reset would only re-render the whole palette.
        let alreadyFresh = windowController.isPoppedToRoot && palette.mode == mode
        // A carried query always opens the screen fresh: restoring the previous one would drop it.
        if query != nil || !(restoring || alreadyFresh) {
            navigate(to: mode)
        }
        if let query { palette.query = query }
        // Before the show: `targetApp` must still name the app in front, and no row may pop in.
        onScreenOpening?(palette.mode)
        var shouldRetryAutofill = false
        if palette.mode == .launcher, query == nil, settings.clipboardAutoFillLauncher {
            switch autofillVerdict {
            case .filled(let text): palette.pastedText = text
            case .waiting: shouldRetryAutofill = true
            case .missed: break
            }
        }
        windowController.show()
        if palette.mode == .fileSearch { fileSearch.search(palette.query) }
        if palette.mode == .menuSearch { menuSearch.filter(palette.query) }
        if palette.mode == .switchWindows { windowSwitch.filter(palette.query) }
        // Re-scan on open so an app uninstalled since the last scan drops out of the launcher.
        if palette.mode == .launcher {
            Task { await appIndex.refresh() }
            onLauncherShown?()
            if shouldRetryAutofill { retryAutofill() }
        }
    }

    /// Root search onto `entry` alone, for a command whose shortcut lacks values.
    func showArguments(of entry: AppEntry, values: [String: String]) {
        showPalette(mode: .launcher, seeding: entry.name)
        // After the show: `prepare` runs inside it and would clear everything set beforehand.
        palette.argumentEntryID = entry.id
        for (field, value) in values {
            palette.commandArguments[PaletteState.argumentKey(entry.id, field)] = value
        }
        palette.pendingArgumentEntryID = entry.id
    }

    func hidePalette(restoreFocus: Bool = true) {
        menuSearch.reset()
        windowSwitch.reset()
        windowController.hide(restoreFocus: restoreFocus)
    }

    /// A row dragged out and landed is a finished errand, so the palette leaves as after a paste.
    func dragLanded() {
        hidePalette(restoreFocus: false)
    }

    func popToRootNow() {
        windowController.popToRootNow()
    }

    var paletteIsCollapsed: Bool {
        settings.compactMode
            && !palette.forceExpanded
            && palette.mode == .launcher
            && palette.query.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var paletteIsIdle: Bool {
        !paletteIsCollapsed
            && !palette.forceExpanded
            && palette.mode == .launcher
            && palette.argumentEntryID == nil
            && palette.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && (palette.pastedText?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
            && !(hasLeadingLauncherCard?() ?? false)
    }

    var palettePresentation: PalettePresentation {
        if paletteIsCollapsed { return .collapsed }
        if paletteIsIdle { return .idle }
        return .expanded
    }

    func expandFromCompact() {
        palette.forceExpanded = true
    }

    func expandFromIdle() {
        palette.forceExpanded = true
    }

    func syncPaletteSize() {
        windowController.applyPresentation(palettePresentation)
    }

    // MARK: - Dragging

    func beginPaletteDrag() {
        windowController.beginDrag()
    }

    func endPaletteDrag() {
        windowController.endDrag()
    }

    // MARK: - Clipboard autofill

    private func observePasteboardChange() {
        autofillPolicy.observe(changeCount: NSPasteboard.general.changeCount, at: .now)
    }

    private var autofillVerdict: ClipboardAutofillPolicy.Verdict {
        let pasteboard = NSPasteboard.general
        let count = pasteboard.changeCount
        return autofillPolicy.consume(
            changeCount: count,
            text: pasteboard.string(forType: .string),
            at: .now
        )
    }

    /// A fresh copy the poll hasn't recorded yet: retry briefly rather than drop it.
    private func retryAutofill() {
        Task { @MainActor in
            let deadline = Date().addingTimeInterval(ClipboardAutofillPolicy.retryWindow)
            while Date() < deadline {
                try? await Task.sleep(for: .milliseconds(
                    Int(ClipboardAutofillPolicy.retryInterval * 1000)
                ))
                guard palette.query.isEmpty, windowController.isVisible else { return }
                if case .filled(let text) = autofillVerdict {
                    palette.pastedText = text
                    return
                }
                if case .missed = autofillVerdict { return }
            }
        }
    }
}
