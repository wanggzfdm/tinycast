import SwiftUI

extension RootPaletteView {
    /// The emoji grid's observers, split out so `stateObservers` stays within type-checker reach.
    @ViewBuilder
    func emojiObservers(_ content: some View, screen: any PaletteScreen) -> some View {
        content
            .onChange(of: vm.emojiCategoryFilter) { land() }
            .onChange(of: core.pinnedEmoji.revision) { emojiGridChanged() }
            .onChange(of: vm.mode == .emoji ? (screen as? EmojiScreen)?.frequentlyUsed : nil) { old, new in
                guard let old, let new else { return }
                (screen as? EmojiScreen)?.frequentlyUsedChanged(from: old, to: new)
                emojiGridChanged()
            }
            .onChange(of: vm.emojiGridColumnsOverride) { emojiGridChanged() }
            .onChange(of: settings.emojiGridColumns) { emojiGridChanged() }
            .onChange(of: vm.emojiGridZoomToken) {
                guard let zoom = vm.emojiGridZoom else { return }
                (screen as? EmojiScreen)?.zoom(zoom)
            }
    }

    /// Pins and density move cells under the selection, and can change an open Actions menu's rows.
    func emojiGridChanged() {
        guard vm.mode == .emoji else { return }
        scroll = ScrollIntent(kind: .follow)
        refreshActionsMenu()
    }

    /// Split from `body` for the same reason `keyHandlers` is: one chain cannot carry them all.
    @ViewBuilder
    func stateObservers(
        _ content: some View, screen: any PaletteScreen, hidesSearchField: Bool
    ) -> some View {
        menuObservers(
            emojiObservers(content, screen: screen)
            // Every show bumps focusToken so the search field refocuses.
            .onChange(of: vm.focusToken) {
                resetCompactSelection()
                searchFocused = !screen.hidesSearchField
            }
            .onChange(of: vm.isVisible) { _, visible in
                resetCompactSelection()
                if visible {
                    triggerContentSettle()
                } else {
                    contentSettled = !Motion.isEnabled
                }
            }
            .onChange(of: vm.isComposing) {
                if vm.isComposing { resetCompactSelection() }
            }
            .onChange(of: compactCommands) {
                compactSelection.reconcile(commands: compactCommands)
            }
            // A preserved screen re-summons as it was left, so a menu must end with the palette.
            .modifier(PaletteHideObserver { if menuOpen { closeMenus() } })
            .onChange(of: vm.query) {
                resetCompactSelection()
                if vm.collapseQueryLineBreaks() { return }
                land(restoringSelection: true)
                if vm.mode == .fileSearch { fileSearch.search(vm.query, filter: vm.fileSearchFilter) }
                if vm.mode == .launcher { core.fileSearchCoordinator.searchFromLauncher(vm.query) }
                if vm.mode == .dictionary { dictionary.lookUp(vm.query) }
                if vm.mode == .menuSearch { menuSearch.filter(vm.query) }
                if vm.mode == .switchWindows { windowSwitch.filter(vm.query) }
                // A command that took over the search text filters its own list.
                if vm.mode == .extensionCommand, let handler = extensionScreen.searchTextHandler {
                    extensions.dispatch(handler: handler, arguments: [vm.query])
                }
            }
            // Anything typed while the command was still starting predates its handler.
            .onChange(of: extensionScreen.searchTextHandler) { previous, handler in
                guard previous == nil, let handler, !vm.query.isEmpty else { return }
                extensions.dispatch(handler: handler, arguments: [vm.query])
            }
            .modifier(ExtensionSelectionForwarder(screen: extensionScreen, selection: vm.selection))
            // A narrower list means the old index points at a different row, or at none.
            .onChange(of: vm.clipboardFilter) { land(restoringSelection: true) }
            // The filter is part of the query, so narrowing re-runs it rather than thinning rows.
            .onChange(of: vm.fileSearchFilter) {
                land()
                fileSearch.search(vm.query, filter: vm.fileSearchFilter)
            }
            .onChange(of: vm.mode) {
                vm.clipboardFilter = .all
                vm.fileSearchFilter = .all
                vm.emojiCategoryFilter = .all
                vm.emojiGridColumnsOverride = nil
                if menuOpen { closeMenus() }
                land(restoringSelection: true)
                searchFocused = !screen.hidesSearchField
                if vm.mode != .uninstall { uninstall.cancel() }
                // Entering with no query is the blank screen's own request for recents.
                if vm.mode == .fileSearch {
                    fileSearch.search(vm.query, filter: vm.fileSearchFilter)
                } else if vm.mode == .launcher {
                    core.fileSearchCoordinator.searchFromLauncher(vm.query)
                } else {
                    fileSearch.cancel()
                }
                if vm.mode == .dictionary {
                    dictionary.lookUp(vm.query)
                } else {
                    dictionary.reset()
                }
                if vm.mode != .menuSearch { menuSearch.reset() }
                if vm.mode != .switchWindows { windowSwitch.reset() }
                if vm.mode != .meetingDetails { calendarStore.clearDetails() }
                if vm.mode != .rooms, vm.mode != .roomWindows { core.roomCoordinator.screensDidClose() }
                // Leaving the screen any other way than Escape still ends the command's session.
                if vm.mode != .extensionCommand, extensions.running != nil {
                    Task { await extensions.stop() }
                }
            }
            // `prepare` may change nothing else, so this still lands the list as freshly opened.
            .onChange(of: vm.resetToken) {
                if menuOpen { closeMenus() }
                land()
            }
            // ⌘. arrives as a token rather than a key press. See `PaletteState.pinChordToken`.
            .onChange(of: vm.pinChordToken) { performShortcut(.pin) }
            .onChange(of: vm.queryRewriteToken) {
                if menuOpen { closeMenus() }
                searchFocused = true
                // Next turn, past the refocus that selects all, so typing extends the answer.
                Task { @MainActor in (hostWindow as? PalettePanel)?.moveFieldEditorCaretToEnd() }
            },
            hidesSearchField: hidesSearchField
        )
    }

    /// Split from `stateObservers`: one chain of this length is past what the type-checker will infer.
    func menuObservers(_ content: some View, hidesSearchField: Bool) -> some View {
        content
            .onChange(of: vm.favoriteSlotToken) {
                if let index = vm.favoriteSlotIndex { performShortcut(.favoriteSlot(index)) }
            }
            // One optional makes "exactly one menu" structural; this only presents it.
            .onChange(of: openMenu) {
                guard menuOpen else { return }
                syncMenuPanel(presenting: true)
            }
            // The hosted tree is its own hierarchy, so the highlight has to be pushed into it.
            .onChange(of: menuSelection) { syncMenuPanel(presenting: false) }
            .onChange(of: vm.menuQuery) { menuQueryChanged() }
            .onDisappear {
                menuPanel.hide()
                (hostWindow as? PalettePanel)?.onHeaderFieldBoundaryArrow = nil
            }
            // The first show builds this view after `prepare`, so no handler saw that reset.
            .onAppear {
                searchFocused = !screen.hidesSearchField
                land()
                focusPendingArgument()
                triggerContentSettle()
            }
            .modifier(SearchFieldHiding(hidden: hidesSearchField, apply: applySearchFieldHiding))
            // Several paths change presentation, so resize the window to match.
            .onChange(of: core.paletteCoordinator.palettePresentation) {
                resetCompactSelection()
                core.paletteCoordinator.syncPaletteSize()
            }
    }
}
