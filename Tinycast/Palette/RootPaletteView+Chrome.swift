import SwiftUI

extension RootPaletteView {
    var topDragStrip: some View {
        Color.clear
            // Compact, it stops at the capsule, so a button keeps its whole press.
            .frame(width: compactCapsuleWidth, height: metrics.size.headerPadding)
            .windowDraggable(settings.paletteDraggable, onBegan: beginDrag, onEnded: endDrag)
    }

    /// A header sliver nothing occupies — safe to drag; the search field handles its own.
    func headerGutter(width: CGFloat) -> some View {
        Color.clear
            .frame(width: width)
            .windowDraggable(settings.paletteDraggable, onBegan: beginDrag, onEnded: endDrag)
    }

    func beginDrag() { core.paletteCoordinator.beginPaletteDrag() }
    func endDrag() { core.paletteCoordinator.endPaletteDrag() }

    /// A command can push a Form over its own list, which takes the keyboard mid-session.
    func applySearchFieldHiding(_ hidden: Bool) {
        searchFocused = !hidden
        if hidden { vm.query = "" }
    }

    func header(
        screen: any PaletteScreen,
        hidesSearchField: Bool,
        showsToolChrome: Bool,
        accessory: PaletteHeaderAccessory?
    ) -> some View {
        headerBar(
            screen: screen, hidesSearchField: hidesSearchField,
            showsToolChrome: showsToolChrome, accessory: accessory)
            // The field stops where the capsule will, so it never runs under a button.
            .frame(width: compactCapsuleWidth)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Behind the row, which a glass container would otherwise paint over.
            .background(alignment: .topLeading) {
                if isCollapsed {
                    CompactBar(
                        commands: compactCommands, selection: compactSelection.command,
                        onRun: runCompactCommand)
                }
            }
            // Next turn, once the show's `land()` and search refocus are done, so neither undoes it.
            .onChange(of: vm.pendingArgumentEntryID) {
                Task { @MainActor in focusPendingArgument() }
            }
            .onChange(of: argumentFocused) { _, field in vm.noteEditingField(field != nil) }
            .onChange(of: quickAI.pendingAttachments.map(\.id)) { refreshAttachmentsMenu() }
    }

    var compactCommands: [CommandID] {
        settings.compactBarCommands.filter(appIndex.isCommandEnabled)
    }

    func resetCompactSelection() {
        compactSelection.command = nil
    }

    func moveCompactSelection(_ step: Int, modifiers: EventModifiers = []) -> Bool {
        guard isCollapsed, vm.query.isEmpty, !vm.isComposing, !menuOpen,
            !vm.isControlListOpen,
            modifiers.isDisjoint(with: [.command, .control, .option, .shift])
        else { return false }
        compactSelection.move(by: step, commands: compactCommands)
        return true
    }

    func activateCompactSelection() {
        guard let command = compactSelection.command else { return }
        runCompactCommand(command)
    }

    func runCompactCommand(_ command: CommandID) {
        guard isCollapsed, vm.isVisible, compactCommands.contains(command) else { return }
        withTransaction(\.disablesAnimations, true) {
            core.launcherCoordinator.runCommand(command)
        }
    }

    /// Where the compact capsule ends beside its buttons; nil while expanded.
    var compactCapsuleWidth: CGFloat? {
        guard isCollapsed else { return nil }
        return CompactBarGeometry(metrics: metrics, count: compactCommands.count)
            .capsuleWidth(revealed: true)
    }

    func headerBar(
        screen: any PaletteScreen,
        hidesSearchField: Bool,
        showsToolChrome: Bool,
        accessory: PaletteHeaderAccessory?
    ) -> some View {
        let extensionCommand: ExtensionCommandScreen? =
            vm.mode == .extensionCommand ? screen as? ExtensionCommandScreen : nil
        let tabOpensChat =
            !isCollapsed && (accessory?.fieldNames.isEmpty ?? true)
            && PaletteTabAction.resolve(
                mode: vm.mode, aiEnabled: settings.aiEnabled,
                clipboardEnabled: settings.clipboardEnabled) == .ask
        return HStack(alignment: .center, spacing: 0) {
            // Matches the list rows and section headers' own indent below.
            headerGutter(width: metrics.spacing.md * 2)
            // Every sub-screen leaves the same way, so the slot reads the same on all of them.
            // A tool's pill owns its own ✕, so the back chevron would double the affordance.
            if vm.mode != .launcher, !showsToolChrome {
                HeaderBackButton(help: backHelp, action: goBack)
            } else {
                Image(systemName: vm.mode.systemImage)
                    .font(metrics.typography.headerIcon)
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
                    .frame(width: metrics.size.headerIconSlot)
                    .windowDraggable(settings.paletteDraggable, onBegan: beginDrag, onEnded: endDrag)
            }
            // slot + xl equals a row's icon + lg, so the query starts where the row titles do.
            headerGutter(width: metrics.spacing.xl)
            // One structural position: a field inside a branch loses first responder when it flips.
            headerField(
                screen: screen, hidesSearchField: hidesSearchField,
                accessory: accessory, extensionCommand: extensionCommand
            )
            .simultaneousGesture(TapGesture().onEnded { resetCompactSelection() })
            if !isCollapsed, !hidesSearchField, !vm.query.isEmpty {
                headerGutter(width: metrics.spacing.sm)
                ClearSearchButton {
                    vm.query = ""
                    searchFocused = true
                }
            }
            if let accessory {
                accessory.view
                // Given room last: at the default priority it would split it with the field.
                Spacer(minLength: 0).layoutPriority(-1)
            }
            if showsToolChrome {
                headerGutter(width: metrics.spacing.md)
                HeaderMenuButton(
                    title: "", systemImage: "ellipsis", isOpen: openMenu == .tool,
                    help: String(localized: "Tool Menu"), action: toggleToolMenu)
            }
            if tabOpensChat {
                headerGutter(width: metrics.spacing.md)
                quickAITabHint
            }
            if !isCollapsed, vm.mode == .clipboard {
                headerGutter(width: metrics.spacing.md)
                ClipboardFilterButton(
                    filter: vm.clipboardFilter, isOpen: openMenu == .clipboardFilter,
                    action: toggleClipboardFilter)
            }
            if !isCollapsed, vm.mode == .fileSearch {
                headerGutter(width: metrics.spacing.md)
                HeaderMenuButton(
                    title: vm.fileSearchFilter.title, systemImage: vm.fileSearchFilter.systemImage,
                    isOpen: openMenu == .fileSearchFilter,
                    help: String(localized: "Filter by type  ⌘P"),
                    action: toggleFileSearchFilter)
            }
            if !isCollapsed, vm.mode == .emoji {
                headerGutter(width: metrics.spacing.md)
                HeaderMenuButton(
                    title: vm.emojiCategoryFilter.title,
                    systemImage: vm.emojiCategoryFilter.systemImage,
                    isOpen: openMenu == .emojiCategory,
                    help: String(localized: "Filter by category  ⌘P"),
                    action: toggleEmojiCategory)
            }
            if !isCollapsed, vm.mode == .ai {
                headerGutter(width: metrics.spacing.md)
                AIModelButton(
                    title: core.aiChatCoordinator.selectedModelTitle(for: quickAI),
                    icon: core.aiChatCoordinator.selectedModelIcon(for: quickAI),
                    isOpen: openMenu == .aiModel,
                    action: toggleAIModel)
                if !core.aiChatCoordinator.reasoningEfforts(for: quickAI).isEmpty {
                    headerGutter(width: metrics.spacing.md)
                    AIReasoningButton(
                        title: core.aiChatCoordinator.selectedReasoningTitle(for: quickAI),
                        isOpen: openMenu == .aiReasoning,
                        action: toggleAIReasoning)
                }
            }
            if !isCollapsed, let command = extensionCommand,
                let searchAccessory = command.searchAccessory
            {
                headerGutter(width: metrics.spacing.md)
                command.searchAccessoryButton(
                    searchAccessory, isOpen: openMenu == .extensionAccessory,
                    action: toggleExtensionSearchAccessory)
            }
            headerGutter(width: metrics.spacing.md * 2)
        }
        // Identical metrics in both states, so typing can't move the search bar.
        .frame(height: metrics.size.headerHeight)
        .padding(.top, metrics.size.headerPadding)
        .padding(.bottom, isCollapsed || showsToolChrome ? metrics.size.headerPadding : metrics.spacing.sm)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) {
            if !isCollapsed {
                Rectangle()
                    .fill(Theme.Colors.separator)
                    .frame(height: 1)
                    .allowsHitTesting(false)
            }
        }
    }

    /// Mode-gated ahead of the cast, which would otherwise cost every other mode a list build.
    var extensionCommandScreen: ExtensionCommandScreen? {
        guard vm.mode == .extensionCommand else { return nil }
        return screen as? ExtensionCommandScreen
    }

    /// Whichever screen offers one; the compact bar has no room for it.
    var headerAccessory: PaletteHeaderAccessory? {
        guard !isCollapsed else { return nil }
        let screen = screen
        return screen.headerAccessory(at: selection(in: screen), focus: $argumentFocused)
    }

    /// Nothing else advertises Tab, so the launcher says where it goes.
    var quickAITabHint: some View {
        BarButton(chrome: .rounded, action: cycleMode) {
            HStack(spacing: metrics.spacing.sm) {
                Text("Quick AI")
                    .font(metrics.typography.bar)
                    .foregroundStyle(Theme.Colors.textSecondary)
                KeyCapChip(text: "⇥", style: .outline)
                    .accessibilityHidden(true)
            }
        }
        .help("Press Tab to ask Quick AI")
    }

    /// Resolved through `PaletteTabAction`, so the hint cannot promise the wrong destination.
    var tabOpensChat: Bool {
        guard !isCollapsed, headerAccessory?.fieldNames.isEmpty ?? true else { return false }
        return PaletteTabAction.resolve(
            mode: vm.mode, aiEnabled: settings.aiEnabled,
            clipboardEnabled: settings.clipboardEnabled) == .ask
    }

    var hidesSearchField: Bool { !isCollapsed && screen.hidesSearchField }

    /// The docked tool pill replaces both the field and the back chevron while a tool owns the panel.
    var showsToolChrome: Bool { hidesSearchField && screen.toolTitle != nil }

    /// The field, kept mounted and hidden rather than swapped: a branch would tear its editor down.
    func headerField(
        screen: any PaletteScreen,
        hidesSearchField: Bool,
        accessory: PaletteHeaderAccessory?,
        extensionCommand: ExtensionCommandScreen?
    ) -> some View {
        let prompt = searchPrompt(accessory: accessory)
        let fieldWidth = hidesSearchField ? nil : accessory.map { searchFieldWidth(for: $0, prompt: prompt) }
        let fieldFloor = fieldWidth.map { min($0, metrics.size.searchFieldMinWidth) }
        return searchField(hidesSearchField: hidesSearchField, searchPrompt: prompt)
            // A ceiling, not a size, so the row squeezes a long query before the strip overruns.
            .frame(minWidth: fieldFloor, maxWidth: fieldWidth)
            // Hidden, an empty field collapses to no width; the docked title bar needs the whole row.
            .frame(maxWidth: hidesSearchField ? .infinity : nil)
            .opacity(hidesSearchField ? 0 : 1)
            .allowsHitTesting(!hidesSearchField)
            .accessibilityHidden(hidesSearchField)
            // Attached after the hiding wrappers, so the bar stays visible, hittable and read.
            .overlay {
                if hidesSearchField, let title = screen.toolTitle {
                    ToolTitleBar(
                        title: title,
                        icon: screen.toolIcon ?? "wrench.and.screwdriver",
                        onClose: goBack)
                }
            }
            // The frame it publishes is where the panel puts an I-beam; hidden, it owns nowhere.
            .onChange(of: hidesSearchField) { _, hidden in
                if hidden { vm.searchFieldFrame = .zero }
            }
    }

    /// Capped to keep the strip on screen; empty, it measures the prompt so the strip follows it.
    func searchFieldWidth(for accessory: PaletteHeaderAccessory, prompt: String) -> CGFloat {
        let font = metrics.typography.searchFieldNSFont
        let text = vm.query.isEmpty ? prompt : vm.query
        let typed = (text as NSString).size(withAttributes: [.font: font]).width
        let chrome = metrics.size.headerIconSlot + metrics.spacing.md * 3 + metrics.spacing.xl
        let room = metrics.size.panelWidth - accessory.width - chrome
        // +3pt so the caret sits after the last glyph rather than on top of it.
        return min(
            max(typed + metrics.scaled(3), metrics.scaled(18)),
            max(room, metrics.size.searchFieldMinWidth))
    }

    func searchPrompt(accessory: PaletteHeaderAccessory?) -> String {
        // Squeezed to the caret, the field has no room for a prompt; beside one it keeps it.
        if accessory?.placement == .afterQuery, vm.mode != .ai { return "" }
        if vm.mode == .extensionCommand, let placeholder = extensionScreen.searchPlaceholder {
            return placeholder
        }
        return vm.mode.placeholder
    }

    /// The one search field — empty it's a drag handle, and any text hands every press to editing.
    func searchField(hidesSearchField: Bool, searchPrompt: String) -> some View {
        @Bindable var vm = vm
        return TextField("", text: $vm.query)
            .textFieldStyle(.plain)
            .font(metrics.typography.searchField)
            .tint(Theme.Colors.textPrimary)
            .focused($searchFocused)
            // Fills the row's height, so there's no gap above it for topDragStrip to meet.
            .frame(maxHeight: .infinity)
            .background(alignment: .leading) {
                if let pasted = vm.pastedText, vm.query.isEmpty, !vm.isComposing {
                    PastedTextChip(text: pasted, missing: CommandCatalog.isMissingPath(pasted)) {
                        // Clicking the chip adopts the copy as typed text, like ZTools.
                        vm.rewriteQuery(pasted)
                        vm.pastedText = nil
                        searchFocused = true
                    } onDismiss: {
                        vm.pastedText = nil
                    }
                    .allowsHitTesting(true)
                } else if vm.query.isEmpty, !vm.isComposing {
                    // An IME's marked text leaves `query` empty, so the placeholder would overlap it.
                    Text(searchPrompt)
                        .font(metrics.typography.searchField)
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .lineLimit(1)
                        // Never a click target: tapping the placeholder must still land the caret.
                        .allowsHitTesting(false)
                }
            }
            // The prompt used to carry this; without it the field would be unlabelled.
            .accessibilityLabel(Text(searchPrompt))
            // Never branches on query — that tore down the field editor mid-keystroke once.
            .overlay {
                if settings.paletteDraggable {
                    EmptyFieldDragHandle(
                        // Marked text leaves `query` empty, and composing it is still editing.
                        isEmpty: vm.query.isEmpty && !vm.isComposing,
                        onBegan: beginDrag, onEnded: endDrag,
                        // A press that never moved was aimed at the field the handle covers.
                        onClick: { searchFocused = true })
                }
            }
            // The panel resolves the pointer against this rather than hit-testing for the field.
            .onGeometryChange(for: CGRect.self) {
                $0.frame(in: .global)
            } action: {
                // A hidden field takes no caret, so it claims no I-beam region either.
                vm.searchFieldFrame = hidesSearchField ? .zero : $0
            }
            .modifier(
                PasteToChipInterceptor(
                    state: { (vm.query, vm.isComposing) },
                    ownsWindow: { $0 === hostWindow },
                    adopt: { text in
                        vm.pastedText = text
                        searchFocused = true
                    })
            )
    }

    /// The Uninstall screen's primary action is destructive, so its pill isn't white.
    var pillTint: Color {
        vm.mode == .uninstall ? Theme.Colors.destructive : .primary
    }

    func bottomBar(
        pillLabel: String, showActionGroup: Bool, formPrimaryShortcut: Bool,
        primaryActionEnabled: Bool, showActions: Bool,
        summary: PaletteSelectionSummary?
    ) -> some View {
        // Floating controls, no bar; the edge dissolve ghosts the rows passing beneath.
        HStack(spacing: 0) {
            if vm.mode == .extensionCommand {
                appMenuButton
                    .modifier(ExtensionToastSlot(extensions: extensions, showing: true))
            } else {
                appMenuButton
                if let summary {
                    selectionSummaryView(summary)
                        .padding(.leading, metrics.spacing.md)
                        .allowsHitTesting(false)
                }
                Spacer(minLength: metrics.spacing.md)
            }
            if showActionGroup {
                actionGroup(
                    pillLabel: pillLabel, formPrimaryShortcut: formPrimaryShortcut,
                    primaryActionEnabled: primaryActionEnabled,
                    showActions: showActions
                )
                .fixedSize()
            }
        }
        .padding(.horizontal, metrics.spacing.md)
        .frame(height: metrics.size.bottomBarHeight)
        .frame(maxWidth: .infinity)
    }

    func selectionSummaryView(_ summary: PaletteSelectionSummary) -> some View {
        HStack(spacing: 5) {
            Text(summary.title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Theme.Colors.textSecondary)
                .lineLimit(1)
            if let subtitle = summary.subtitle, !subtitle.isEmpty {
                Text("·")
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.Colors.textTertiary)
                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.Colors.textTertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    func triggerContentSettle() {
        guard !isCollapsed, Motion.isEnabled else {
            contentSettled = true
            return
        }
        contentSettled = false
        Task { @MainActor in
            guard vm.isVisible, !isCollapsed, Motion.isEnabled else {
                contentSettled = true
                return
            }
            withAnimation(.timingCurve(0.16, 1, 0.3, 1, duration: 0.16)) {
                contentSettled = true
            }
        }
    }
}
