import SwiftUI

struct RootPaletteView: View {
    @Environment(AppCore.self) var core
    @Environment(PaletteState.self) var vm
    @Environment(AppIndex.self) var appIndex
    @Environment(ClipboardStore.self) var store
    @Environment(FavoritesStore.self) var favorites
    @Environment(VisibilityStore.self) var visibility
    @Environment(CalculatorHistoryStore.self) var calcHistory
    /// Observed so the card re-evaluates when a snapshot lands or consent changes.
    @Environment(CurrencyRateStore.self) var currencyRates
    @Environment(EmojiIndex.self) var emojiIndex
    @Environment(FrequentEmojiStore.self) var frequentEmoji
    @Environment(FileSearchSession.self) var fileSearch
    @Environment(DictionarySession.self) var dictionary
    @Environment(MenuSearchSession.self) var menuSearch
    @Environment(WindowSwitchSession.self) var windowSwitch
    @Environment(CalendarStore.self) var calendarStore
    /// Observed so the join card's countdown redraws on the minute boundary.
    @Environment(MeetingClock.self) var meetingClock
    @Environment(UninstallSession.self) var uninstall
    @Environment(QuicklinkStore.self) var quicklinks
    @Environment(SnippetsStore.self) var snippets
    @Environment(ExtensionManager.self) var extensions
    @Environment(AppSettings.self) var settings
    @Environment(\.metrics) var metrics
    @Environment(\.openURL) var openURL
    @FocusState var searchFocused: Bool
    /// Kept apart from the search field's own focus. See docs/features/palette.md.
    @FocusState var argumentFocused: String?
    /// Which in-window menu is open; at most one, so the state cannot disagree with itself.
    @State var openMenu: OpenMenu?
    /// Sampled once by `openActions`, so the running-only rows can't appear while the menu is up.
    @State var selectionIsRunning = false
    @State var menuSelection = 0
    /// The argument field whose choices are up, so `menuContent` can rebuild the same menu.
    @State var argumentOptionsField: String?
    @State var inputOptions: PopoverMenuContent?
    @State var menuPanel = MenuPanelController()
    /// The palette's own window, reported by `WindowReader`; the menu hangs off its frame.
    @State var hostWindow: NSWindow?
    /// The pending scroll request; modes are exclusive, so one piece of state serves all.
    @State var scroll = ScrollIntent(kind: .top)
    @State var compactSelection = CompactBarSelection()
    @State var contentSettled = true

    /// Compact vs. full; the source of truth is on `AppCore`, so the two can't disagree.
    var isCollapsed: Bool { core.paletteCoordinator.paletteIsCollapsed }
    var isIdleLauncher: Bool { core.paletteCoordinator.paletteIsIdle }

    var renderingOutset: CGFloat { isCollapsed ? Theme.Size.paletteGlassOutset : 0 }

    var screen: any PaletteScreen {
        switch vm.mode {
        case .launcher:
            return LauncherScreen(
                appIndex: appIndex, favorites: favorites, visibility: visibility,
                currencyRates: currencyRates, core: core, vm: vm, running: selectionIsRunning,
                meeting: core.calendarCoordinator.cardedMeeting, now: meetingClock.now,
                isIdleSingleRow: isIdleLauncher,
                openActions: openActions, openArgumentOptions: openArgumentOptions,
                scrollToFollow: { scroll = ScrollIntent(kind: .follow) },
                onExpandAll: { core.paletteCoordinator.expandFromIdle() })
        case .uninstall:
            return UninstallScreen(
                session: uninstall, core: core, vm: vm, openActions: openActions)
        case .quicklinks:
            return QuicklinkListScreen(
                store: quicklinks, core: core, vm: vm, openActions: openActions,
                openArgumentOptions: openArgumentOptions)
        case .quicklinkEditor:
            return QuicklinkEditorScreen(
                coordinator: core.quicklinkCoordinator, openMenuCorner: menuCorner,
                openInputMenu: openInputOptions)
        case .snippets:
            return SnippetsScreen(
                store: snippets, core: core, vm: vm, openActions: openActions)
        case .snippetEditor:
            return SnippetEditorScreen(
                coordinator: core.snippetCoordinator, openInputMenu: openInputOptions)
        case .emoji:
            return EmojiScreen(
                index: emojiIndex, frequent: frequentEmoji, pinned: core.pinnedEmoji, core: core, vm: vm,
                tone: settings.emojiSkinTone, defaultColumns: settings.emojiGridColumns,
                openActions: openActions)
        case .fileSearch:
            return FileSearchScreen(
                session: fileSearch, core: core, vm: vm, openActions: openActions)
        case .menuSearch:
            return MenuSearchScreen(
                session: menuSearch, core: core, vm: vm, openActions: openActions)
        case .switchWindows:
            return WindowSwitchScreen(session: windowSwitch, core: core)
        case .rooms:
            return RoomsScreen(coordinator: core.roomCoordinator, session: core.roomSession, vm: vm)
        case .roomWindows:
            return RoomPickerScreen(
                coordinator: core.roomCoordinator, session: core.roomSession, vm: vm)
        case .schedule:
            return ScheduleScreen(
                store: calendarStore, clock: meetingClock, core: core, vm: vm,
                openActions: openActions)
        case .eventEditor:
            return EventEditorScreen(
                coordinator: core.calendarCoordinator, openMenuCorner: menuCorner,
                openInputMenu: openInputOptions)
        case .customCommandEditor:
            return CustomCommandEditorScreen(
                coordinator: core.customCommandCoordinator, openMenuCorner: menuCorner,
                openInputMenu: openInputOptions)
        case .customCommands:
            return CustomCommandListScreen(
                store: core.customCommands, coordinator: core.customCommandCoordinator,
                vm: vm, metrics: metrics, openActions: openActions)
        case .meetingDetails:
            return MeetingDetailsScreen(store: calendarStore, core: core)
        case .clipboard:
            return ClipboardScreen(
                store: store, core: core, vm: vm, openActions: openActions,
                scrollToFollow: { scroll = ScrollIntent(kind: .follow) })
        case .ai:
            return AIScreen(
                vm: vm, metrics: metrics, chat: quickAI,
                coordinator: core.quickAICoordinator, chatCoordinator: core.aiChatCoordinator,
                openAttachments: toggleAIAttachments)
        case .aiHistory:
            return ChatHistoryScreen(
                history: core.chatHistory, chat: quickAI, coordinator: core.quickAICoordinator,
                vm: vm, openActions: openActions, metrics: metrics)
        case .dictionary:
            return DictionaryScreen(session: dictionary, core: core, vm: vm)
        case .calculatorHistory:
            return CalculatorHistoryScreen(
                history: calcHistory, currencyRates: currencyRates, core: core, vm: vm,
                openActions: openActions)
        case .jsonTool:
            return JSONToolScreen(
                coordinator: core.jsonToolCoordinator, initialText: vm.jsonToolText, vm: vm)
        case .webTool:
            return WebToolScreen(coordinator: core.webToolCoordinator, vm: vm)
        case .extensionCommand:
            return ExtensionCommandScreen(
                screen: extensionScreen, extensions: extensions, vm: vm, openActions: openActions)
        }
    }

    var extensionScreen: ExtensionScreen {
        guard vm.mode == .extensionCommand, case .rendered(let tree) = extensions.state else {
            return .empty
        }
        return ExtensionScreen(tree: tree, query: vm.query)
    }

    func handleFormReturn(_ press: KeyPress) -> KeyPress.Result {
        guard !vm.isEditingField, !vm.isComposing else { return .ignored }
        let modifiers = press.modifiers.intersection([.command, .control, .option, .shift])
        guard modifiers == .command else { return .ignored }
        activateSelection()
        return .handled
    }

    var isExtensionForm: Bool {
        vm.mode == .extensionCommand && extensionScreen.kind == .form
    }

    /// Selection clamped into the results: one source for highlight, preview and activation.
    func selection(count: Int) -> Int {
        count == 0 ? 0 : min(max(vm.selection, 0), count - 1)
    }

    /// Takes a resolved screen — reaching `rows` costs a list build, so callers resolve it once.
    func selection(in screen: any PaletteScreen) -> Int {
        selection(count: screen.rows.count)
    }

    var menuOpen: Bool { openMenu != nil }

    var body: some View {
        // Resolve the screen once per render, so the flat index can't drift from the rows.
        let screen = screen
        let count = screen.rows.count
        let sel = selection(count: count)
        let hidesSearchField = !isCollapsed && screen.hidesSearchField
        let showsToolChrome = hidesSearchField && screen.toolTitle != nil
        let accessory = isCollapsed ? nil : screen.headerAccessory(at: sel, focus: $argumentFocused)
        let summary = screen.footerSummary(at: sel)
        let settleActive = !isCollapsed && Motion.isEnabled && !contentSettled
        // An extension's Form has no rows to count, but ↵ still acts.
        let showActionGroup =
            (count > 0 || screen.actsWithoutRows)
            && screen.hasPrimaryAction(at: sel)

        // One header position, so focus survives the swap. See docs/features/palette.md.
        return keyHandlers(
            stateObservers(
                Group {
                    if isCollapsed {
                        Color.clear
                    } else {
                        screen.body(selection: sel, scroll: scroll)
                            .scaleEffect(settleActive ? 0.985 : 1, anchor: .top)
                            .offset(y: settleActive ? -4 : 0)
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    header(
                        screen: screen, hidesSearchField: hidesSearchField,
                        showsToolChrome: showsToolChrome, accessory: accessory)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !isCollapsed, !isIdleLauncher {
                        bottomBar(
                            pillLabel: screen.primaryActionTitle, showActionGroup: showActionGroup,
                            formPrimaryShortcut: screen.hidesSearchField && screen.actsWithoutRows,
                            primaryActionEnabled: screen.isPrimaryActionEnabled(at: sel),
                            showActions: screen.hasActions(at: sel),
                            summary: summary)
                    }
                }
                // No title bar, so this thin top margin is the only place left to grab the panel.
                .overlay(alignment: .topLeading) { topDragStrip }
                // The menu lives in its own window; this only reports the one to hang it from.
                .background(
                    WindowReader {
                        hostWindow = $0
                        installHeaderArrowHandler(in: $0)
                    }
                )
                // The window's frame is the size source, so the glass and clip stay matched.
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                // Hidden rather than unmounted, so expanding never shows a frame without glass.
                .background(GlassEffectView().opacity(isCollapsed ? 0 : 1))
                .overlay {
                    Theme.Colors.dialogDimming
                        .opacity(core.isDimmingPaletteForDialog && !isCollapsed ? 1 : 0)
                        .allowsHitTesting(false)
                }
                .animation(
                    .easeOut(
                        duration: core.isDimmingPaletteForDialog
                            ? Theme.Duration.dialogEnter : Theme.Duration.dialogExit),
                    value: core.isDimmingPaletteForDialog
                )
                .clipShape(
                    RoundedRectangle(
                        cornerRadius: isCollapsed ? 0 : metrics.radius.panel, style: .continuous
                    )
                    .inset(by: -renderingOutset))
                .overlay {
                    if !isCollapsed {
                        RoundedRectangle(cornerRadius: metrics.radius.panel, style: .continuous)
                            .strokeBorder(Theme.Colors.border, lineWidth: 1)
                            .allowsHitTesting(false)
                    }
                },
                screen: screen,
                hidesSearchField: hidesSearchField),
            selection: sel
        )
        .padding(renderingOutset)
    }
}
