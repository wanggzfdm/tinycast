import AppKit
import SwiftUI

/// The root search: favorites, meetings, suggestions, then one section per kind, led by any card.
struct LauncherScreen: PaletteScreen {
    let appIndex: AppIndex
    let favorites: FavoritesStore
    let visibility: VisibilityStore
    let core: AppCore
    let vm: PaletteState
    /// Sampled by `openActions`, so Restart and Quit can't move while the menu is up.
    let running: Bool
    /// The join card's meeting, resolved by the coordinator; nil unless one is due.
    let meeting: MeetingEvent?
    let now: Date
    let isIdleSingleRow: Bool
    let openActions: () -> Void
    let openArgumentOptions: (String) -> Void
    /// Called when an action reorders the list, so the highlight scrolls back into view.
    let scrollToFollow: () -> Void
    let onExpandAll: () -> Void

    private let results: [AppEntry]
    /// Content tools move below ordinary results, except clipboard text promotes them above app grids.
    private let tools: [AppEntry]
    private let toolsLead: Bool
    private let calc: CalcResult?
    private let color: ColorValue?
    /// Only the empty query pins favorites — a category shows its sections without one of its own.
    private let pinsFavorites: Bool
    private let pinnedFavorites: [FavoritesStore.Item]
    /// How many follow the favorites as Meetings; zero unless the field is empty.
    private let meetingCount: Int
    /// How many follow the meetings as Suggestions; zero unless the field is empty.
    private let suggestionCount: Int
    private let matchCount: Int
    private let files: [FileSearchResult]
    /// The `Use "…" with` section, below every result; empty unless something is typed.
    private let fallbacks: [(fallback: Fallback, entry: AppEntry)]
    private let sections: [LauncherSection]
    private let layoutBands: [LauncherLayout.Band]
    /// Resolved in `init`: the palette indexes this several times per event, so it can't recompute.
    let rows: [Row]

    init(
        appIndex: AppIndex, favorites: FavoritesStore, visibility: VisibilityStore,
        currencyRates: CurrencyRateStore, core: AppCore, vm: PaletteState, running: Bool,
        meeting: MeetingEvent?, now: Date, isIdleSingleRow: Bool = false,
        openActions: @escaping () -> Void, openArgumentOptions: @escaping (String) -> Void,
        scrollToFollow: @escaping () -> Void, onExpandAll: @escaping () -> Void = {}
    ) {
        self.appIndex = appIndex
        self.favorites = favorites
        self.visibility = visibility
        self.core = core
        self.vm = vm
        self.running = running
        self.now = now
        self.isIdleSingleRow = isIdleSingleRow
        self.openActions = openActions
        self.openArgumentOptions = openArgumentOptions
        self.scrollToFollow = scrollToFollow
        self.onExpandAll = onExpandAll

        // Listed even when hidden from search: the shortcut that opened it must still be answered.
        let pinned = vm.argumentEntryID.flatMap(core.customCommands.command(entryID:))
            .map(AppEntry.init).flatMap { $0.name == vm.query ? $0 : nil }
        let ordered =
            pinned.map { AppIndex.Results(entries: [$0], matchCount: 1) }
            ?? appIndex.orderedResults(
                query: vm.query, visibility: visibility, favorites: favorites, hotKeys: core.hotKeys)
        var results = ordered.entries
        let fileCreationCommands = [CommandID.createFile, .createFolder]
        // Finder gives these actions a concrete destination, so they stay visible whatever is
        // typed; their rows follow matched apps, so a real hit still owns Enter. Placed after
        // favorites are split off, since the index counts favorites from the front of the list.
        var pendingFileCreation = false
        if core.fileCreationCoordinator.finderWasFrontmost, pinned == nil {
            results.removeAll { entry in
                CommandCatalog.command(for: entry).map(fileCreationCommands.contains) ?? false
            }
            pendingFileCreation = true
        } else {
            results.removeAll { entry in
                CommandCatalog.command(for: entry).map(fileCreationCommands.contains) ?? false
            }
        }
        var matchCount = ordered.matchCount + (core.fileCreationCoordinator.finderWasFrontmost ? 2 : 0)
        // A typed web address leads: nothing the index holds answers it better.
        var browserLeads = false
        if !isIdleSingleRow, pinned == nil, let browser = CommandCatalog.openInBrowser(for: vm.query),
            visibility.isVisible(browser)
        {
            results.insert(browser, at: 0)
            matchCount += 1
            browserLeads = true
        }
        // No card over a pinned row: its fields hang off the selection, which must start on it.
        let calc =
            !isIdleSingleRow && pinned == nil
            ? CalcMemo.evaluate(vm.query, rates: currencyRates.rates, format: core.calcNumberFormat) : nil
        // After the calculator: `#FF5733` is never arithmetic, so the two can't both answer.
        let color = !isIdleSingleRow && calc == nil && pinned == nil ? ColorValue.parse(vm.query) : nil
        let files = !isIdleSingleRow && pinned == nil ? core.fileSearchCoordinator.launcherFiles(for: vm.query) : []
        let fallbacks = isIdleSingleRow ? [] : core.fallbackCoordinator.entries(for: vm.query)
        let pinsFavorites = vm.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let pinnedFavorites = favorites.orderedItems(
            entries: Array(results.prefix(ordered.favoriteCount)),
            files: pinsFavorites ? core.fileSearchCoordinator.favoriteFiles : [])
        results.removeFirst(ordered.favoriteCount)
        // Path/JSON answers and the clipboard's file: content rows lead the section they join.
        // Favorites are already split out, so this lands between Suggestions and the matches.
        if pendingFileCreation {
            let leadingRows = (browserLeads ? 1 : 0)
                + (pinsFavorites ? ordered.meetingCount + ordered.suggestionCount : 0)
            let insertion = LauncherContentPlacement.fileCreationInsertionIndex(
                in: results, leadingRows: leadingRows)
            results.insert(contentsOf: fileCreationCommands.map { CommandCatalog.makeEntry($0) }, at: insertion)
        }
        var tools: [AppEntry] = []
        if !isIdleSingleRow, pinned == nil {
            let matchQuery = vm.pastedText ?? vm.query
            var content = Self.cachedContentMatches(for: matchQuery, pasted: vm.pastedText != nil)
            // A copied file has no text to chip, so the empty query is its one chance to lead.
            if vm.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                let fileEntry = Self.clipboardFileEntry()
            {
                content.append(fileEntry)
            }
            if LauncherContentPlacement.separatesTools(entries: results) {
                tools = content
            } else {
                results.insert(contentsOf: content, at: (pinsFavorites ? ordered.meetingCount : 0)
                    + (pinsFavorites ? ordered.suggestionCount : 0))
                matchCount += content.count
            }
        }
        let toolsLead = LauncherContentPlacement.toolsLead(
            query: vm.query, pastedText: vm.pastedText)
        // At most one of them leads, so the flat index keeps a single-row offset.
        let meeting = pinsFavorites ? meeting : nil
        self.meeting = meeting
        self.results = results
        self.tools = tools
        self.toolsLead = toolsLead
        self.calc = calc
        self.files = files
        self.fallbacks = fallbacks
        self.color = color
        self.pinsFavorites = pinsFavorites
        self.pinnedFavorites = pinnedFavorites
        self.meetingCount = pinsFavorites ? ordered.meetingCount : 0
        self.suggestionCount = pinsFavorites ? ordered.suggestionCount : 0
        self.matchCount = matchCount
        let card: LauncherList.LeadCard? =
            if let calc {
                .calc(calc)
            } else if let color {
                .color(color)
            } else {
                meeting.map { .meeting($0, now: now) }
            }
        let cardRow: Row? =
            if let calc {
                .calc(calc)
            } else if let color {
                .color(color)
            } else {
                meeting.map(Row.meeting)
            }
        var builtSections: [LauncherSection] = []
        var nextIndex = 0
        func appendSection(
            id: String, title: String, icon: String, style: LauncherSection.Style,
            showsCount: Bool, configure: (() -> Void)? = nil, configureHelp: String? = nil,
            entries: [(row: Row, slot: Character?)]
        ) {
            guard !entries.isEmpty else { return }
            let items = entries.map { pair in
                defer { nextIndex += 1 }
                return LauncherSection.Item(
                    id: pair.row.id, row: pair.row, flatIndex: nextIndex, favoriteSlot: pair.slot)
            }
            builtSections.append(
                LauncherSection(
                    id: id, title: title, icon: icon, style: style, showsCount: showsCount,
                    configure: configure, configureHelp: configureHelp, items: items))
        }
        if isIdleSingleRow {
            var favoriteSlots: [String: Character] = [:]
            var favoriteEntries: [AppEntry] = []
            for (index, item) in pinnedFavorites.enumerated() {
                if case .entry(let entry) = item {
                    favoriteEntries.append(entry)
                    if let slot = FavoriteSlots.digit(at: index) {
                        favoriteSlots[entry.id] = slot
                    }
                }
            }
            let suggestions = Array(results.dropFirst(self.meetingCount).prefix(self.suggestionCount))
            let tail = results.dropFirst(self.meetingCount + self.suggestionCount)
            let fallbackEntries = tail.filter { $0.kind == .application }
                + tail.filter { $0.kind != .application }
            let recommended = LauncherLayout.idleRecommendations(
                favorites: favoriteEntries, suggestions: suggestions,
                fallbackEntries: fallbackEntries, id: \.id)
            appendSection(
                id: "recommended", title: String(localized: "Recommended"), icon: "sparkles",
                style: .grid, showsCount: false,
                entries: recommended.map { (.entry($0), favoriteSlots[$0.id]) })
        } else if !pinsFavorites {
            if let card, let cardRow {
                appendSection(
                    id: "card", title: card.sectionTitle, icon: card.icon,
                    style: .card, showsCount: false, entries: [(cardRow, nil)])
            }
            let buckets = LauncherLayout.categorizedSearchBuckets(
                ranked: results, trailingTools: tools, category: { $0.kind.launcherCategory })
            for bucket in buckets {
                appendSection(
                    id: "cat-\(bucket.category)",
                    title: bucket.category.title,
                    icon: bucket.category.icon,
                    style: bucket.category.usesGrid ? .grid : .list,
                    showsCount: true,
                    entries: bucket.items.map { (.entry($0), nil) })
            }
            if !files.isEmpty {
                appendSection(
                    id: "files", title: String(localized: "Files"), icon: "doc",
                    style: .list, showsCount: true,
                    entries: files.map { (.file($0), nil) })
            }
            if !fallbacks.isEmpty {
                appendSection(
                    id: "fallbacks",
                    title: Fallback.sectionTitle(query: vm.query),
                    icon: "magnifyingglass",
                    style: .list,
                    showsCount: false,
                    configure: core.fallbackCoordinator.showSettings,
                    configureHelp: String(localized: "Configure Fallbacks…"),
                    entries: fallbacks.map { (.fallback($0.fallback, $0.entry), nil) })
            }
        } else {
            if let card, let cardRow {
                appendSection(
                    id: "card", title: card.sectionTitle, icon: card.icon,
                    style: .card, showsCount: false, entries: [(cardRow, nil)])
            }
            if toolsLead, !tools.isEmpty {
                appendSection(
                    id: "quick-tools", title: String(localized: "Quick Tools"), icon: "bolt.fill",
                    style: .list, showsCount: true,
                    entries: tools.map { (.entry($0), nil) })
            }
            if !pinnedFavorites.isEmpty {
                let allEntryFavorites = pinnedFavorites.allSatisfy {
                    if case .entry = $0 { return true }
                    return false
                }
                appendSection(
                    id: "favorites", title: String(localized: "Favorites"), icon: "star.fill",
                    style: allEntryFavorites ? .grid : .list, showsCount: false,
                    entries: pinnedFavorites.enumerated().map { index, item in
                        (Row(item), FavoriteSlots.digit(at: index))
                    })
            }
            let meetings = Array(results.prefix(self.meetingCount))
            if !meetings.isEmpty {
                appendSection(
                    id: "meetings", title: String(localized: "Meetings"), icon: "calendar",
                    style: .list, showsCount: true,
                    entries: meetings.map { (.entry($0), nil) })
            }
            let suggestions = Array(results.dropFirst(self.meetingCount).prefix(self.suggestionCount))
            if !suggestions.isEmpty {
                appendSection(
                    id: "recommended", title: String(localized: "Recommended"), icon: "sparkles",
                    style: .grid, showsCount: false,
                    entries: suggestions.map { (.entry($0), nil) })
            }
            let browseEntries = Array(results.dropFirst(self.meetingCount + self.suggestionCount))
                + (toolsLead ? [] : tools)
            for bucket in LauncherLayout.categorizedBrowseBuckets(
                entries: browseEntries, category: { $0.kind.launcherCategory })
            {
                appendSection(
                    id: "cat-\(bucket.category)",
                    title: bucket.category.title,
                    icon: bucket.category.icon,
                    style: bucket.category.usesGrid ? .grid : .list,
                    showsCount: true,
                    entries: bucket.items.map { (.entry($0), nil) })
            }
        }
        self.sections = builtSections
        self.layoutBands = LauncherLayout.bands(
            fromSections: builtSections.map { (count: $0.items.count, isGrid: $0.style == .grid) })
        self.rows = builtSections.flatMap { $0.items.map(\.row) }
    }

    /// The card is a row like any other, so the flat selection indexes `rows` with no offset.
    enum Row: Equatable, Identifiable {
        case calc(CalcResult)
        case meeting(MeetingEvent)
        case color(ColorValue)
        case entry(AppEntry)
        /// Prefixed, because an application's entry id is the same bundle path a file hit carries.
        case file(FileSearchResult)
        /// Prefixed, because the same command can also be a ranked hit above its own fallback row.
        case fallback(Fallback, AppEntry)

        init(_ favorite: FavoritesStore.Item) {
            switch favorite {
            case .entry(let entry): self = .entry(entry)
            case .file(let file): self = .file(file)
            }
        }

        var favoriteKey: String? {
            switch self {
            case .entry(let entry):
                CommandCatalog.isQueryDriven(entry) ? nil : entry.preferenceKey
            case .file(let file): file.favoriteKey
            default: nil
            }
        }

        var id: String {
            switch self {
            case .calc: return "calc-card"
            case .meeting: return "meeting-card"
            case .color: return "color-card"
            case .entry(let app): return app.id
            case .file(let result): return "file-" + result.id
            case .fallback(let fallback, _): return "fallback-" + fallback.id
            }
        }
    }

    /// The pill carries no selection, so the screen applies the clamp the palette applies.
    private var clampedSelection: Int {
        let count = rows.count
        return count == 0 ? 0 : min(max(vm.selection, 0), count - 1)
    }

    var primaryActionTitle: String {
        switch row(at: clampedSelection) {
        case .calc: return String(localized: "Copy Answer")
        case .color: return String(localized: "Copy Color")
        case .meeting(let meeting):
            return meeting.link == nil
                ? String(localized: "Open in Calendar") : String(localized: "Join Meeting")
        case .entry(let app): return app.kind.descriptor.openVerb.resolved()
        case .file(let result):
            return result.isDirectory ? String(localized: "Open Folder") : String(localized: "Open File")
        case .fallback(let fallback, _): return fallback.openVerb
        case nil: return String(localized: "Open Application")
        }
    }

    private func row(at selection: Int) -> Row? {
        rows.indices.contains(selection) ? rows[selection] : nil
    }

    /// What the controls are is the owning feature's business; this only forwards.
    func headerAccessory(
        at selection: Int, focus: FocusState<String?>.Binding
    )
        -> PaletteHeaderAccessory?
    {
        guard let entry = entry(at: selection) else { return nil }
        // A quicklink asks for its values in root search too, so the fallback never leaves it.
        if entry.kind == .quicklink {
            return QuicklinkArgumentsAccessory.make(
                quicklink: quicklink(for: entry), core: core, vm: vm, focus: focus,
                placement: .afterQuery, onOpenOptions: openArgumentOptions,
                onSubmit: { activate(at: selection) })
        }
        if entry.kind == .customCommand {
            return CustomCommandArgumentsAccessory.make(
                command: core.customCommands.command(entryID: entry.id), vm: vm,
                metrics: core.settings.interfaceSize.metrics, focus: focus,
                onSubmit: { activate(at: selection) })
        }
        return ExtensionArgumentsAccessory.make(
            entry: entry, coordinator: core.extensionCoordinator,
            values: { name in headerFieldBinding(entry: entry, name: name) },
            focus: focus, metrics: core.settings.interfaceSize.metrics,
            onSubmit: { activate(at: selection) })
    }

    private func headerFieldBinding(entry: AppEntry, name: String) -> Binding<String> {
        let key = PaletteState.argumentKey(entry.id, name)
        return Binding(get: { vm.commandArguments[key] ?? "" }, set: { vm.commandArguments[key] = $0 })
    }

    private func quicklink(for entry: AppEntry) -> Quicklink? {
        Quicklink.id(fromEntryID: entry.id).flatMap(core.quicklinks.quicklink)
    }

    private func entry(at selection: Int) -> AppEntry? {
        guard case .entry(let app) = row(at: selection) else { return nil }
        return app
    }

    private func file(at selection: Int) -> FileSearchResult? {
        guard case .file(let result) = row(at: selection) else { return nil }
        return result
    }

    private func isCardSelected(_ selection: Int) -> Bool {
        switch row(at: selection) {
        case .calc, .meeting, .color: return true
        case .entry, .file, .fallback, nil: return false
        }
    }

    private var leadCard: LauncherList.LeadCard? {
        if let calc { return .calc(calc) }
        if let color { return .color(color) }
        return meeting.map { .meeting($0, now: now) }
    }

    /// An error card is selectable but has no action: it must drive neither the pill nor ⌘K.
    func hasPrimaryAction(at selection: Int) -> Bool {
        guard case .calc(let result) = row(at: selection) else { return true }
        return result.isActionable
    }

    func actions(at selection: Int) -> PopoverMenuContent? {
        switch row(at: selection) {
        case .calc(let result):
            return result.isActionable ? CalcActionsMenu.content(result: result, core: core) : nil
        case .color(let color):
            return ColorActionsMenu.content(color: color, core: core)
        case .meeting(let meeting):
            return MeetingActionsMenu.content(meeting: meeting, core: core)
        case .entry(let app):
            return AppActionsMenu.content(
                app: app, searchQuery: vm.query, core: core, running: running,
                favorites: favoriteActions(for: .entry(app), at: selection),
                onResetRanking: {
                    core.launcherCoordinator.resetRanking(for: app)
                    // Reset can move the item; keep the highlight on the item whose action ran.
                    if let index = rows.firstIndex(of: .entry(app)) { vm.selection = index }
                },
                onHideFromSearch: { _ = hideFromSearch(at: selection) })
        case .file(let result):
            return FileSearchActionsMenu.content(
                result: result, core: core, target: vm.pasteTarget,
                favorites: favoriteActions(for: .file(result), at: selection))
        case .fallback(let fallback, let app):
            return FallbackActionsMenu.content(
                fallback: fallback, entry: app, query: vm.query, core: core)
        case nil:
            return nil
        }
    }

    func activate(at selection: Int) {
        switch row(at: selection) {
        // Error cards no-op — copyCalculatorResult only acts on value payloads.
        case .calc(let result): core.calculatorCoordinator.copyCalculatorResult(result)
        case .color(let color):
            core.clipboardCoordinator.copyColor(color, as: ColorFormat.primary(for: color))
        case .meeting(let meeting): core.calendarCoordinator.activateMeeting(id: meeting.id)
        case .entry(let app):
            core.launcherCoordinator.launch(
                app, searchQuery: vm.pastedText ?? vm.query,
                arguments: core.launcherCoordinator.argumentValues(for: app))
        case .file(let result): core.fileSearchCoordinator.open(result)
        case .fallback(let fallback, _):
            core.fallbackCoordinator.run(fallback, query: vm.query)
        case nil: break
        }
    }

    /// The card's meeting or a meeting row's; both answer the meeting menu's chords.
    private func meeting(at selection: Int) -> MeetingEvent? {
        switch row(at: selection) {
        case .meeting(let meeting): return meeting
        case .entry(let app) where app.kind == .meeting:
            return core.calendarCoordinator.meeting(entryID: app.id)
        default: return nil
        }
    }

    /// ⌘↵ — a meeting copies its link, an answer becomes the query, an entry on disk is revealed.
    func secondary(at selection: Int) -> Bool {
        if let meeting = meeting(at: selection) {
            return MeetingActionsMenu.secondary(meeting: meeting, core: core)
        }
        if case .calc(let result) = row(at: selection) {
            return core.calculatorCoordinator.putAnswerInSearchBar(result)
        }
        if let file = file(at: selection) {
            core.fileSearchCoordinator.showInFinder(file)
            return true
        }
        guard let app = entry(at: selection), app.canRevealInFinder else { return false }
        core.launcherCoordinator.showInFinder(app)
        return true
    }

    func footerSummary(at selection: Int) -> PaletteSelectionSummary? {
        guard let row = row(at: selection) else { return nil }
        switch row {
        case .calc(let result):
            switch result.payload {
            case .value(let display, _):
                return PaletteSelectionSummary(title: display, subtitle: result.expression)
            case .error(let message):
                return PaletteSelectionSummary(title: message, subtitle: result.expression)
            }
        case .color(let color):
            return PaletteSelectionSummary(
                title: ColorFormat.primary(for: color).string(for: color),
                subtitle: String(localized: "Color"))
        case .meeting(let meeting):
            return PaletteSelectionSummary(title: meeting.title, subtitle: meeting.calendarName)
        case .entry(let app):
            let subtitle: String? =
                if let sub = app.subtitle, !sub.isEmpty {
                    sub
                } else if app.kind == .application && core.runningApps.isRunning(app) {
                    String(localized: "Running")
                } else {
                    app.kindLabel
                }
            return PaletteSelectionSummary(title: app.name, subtitle: subtitle)
        case .file(let result):
            return PaletteSelectionSummary(title: result.name, subtitle: result.parentPath)
        case .fallback(let fallback, let app):
            return PaletteSelectionSummary(title: app.name, subtitle: fallback.openVerb)
        }
    }

    // MARK: - Grid navigation

    func move(_ delta: Int, axis: PaletteAxis, from selection: Int) -> Int? {
        let layoutAxis: LauncherLayout.Axis = axis == .horizontal ? .horizontal : .vertical
        return LauncherLayout.move(
            delta, axis: layoutAxis, from: selection, in: layoutBands, totalCount: rows.count)
    }

    @MainActor private static var contentMatchCache:
        (query: String, pasted: Bool, minute: Int, entries: [AppEntry])?

    @MainActor private static func cachedContentMatches(for query: String, pasted: Bool) -> [AppEntry] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        if trimmed.hasPrefix("/") || trimmed == "~" || trimmed.hasPrefix("~/") {
            return CommandCatalog.contentMatches(for: query, pasted: pasted)
        }
        let minute = Int(Date().timeIntervalSince1970 / 60)
        if let cache = contentMatchCache,
            cache.query == query, cache.pasted == pasted, cache.minute == minute
        {
            return cache.entries
        }
        let entries = CommandCatalog.contentMatches(for: query, pasted: pasted)
        contentMatchCache = (query, pasted, minute, entries)
        return entries
    }

    /// Memoized per pasteboard generation: `init` runs per keystroke, so decoding file URLs on
    /// every render would read the board far more often than the board changes.
    @MainActor private static var fileEntryCache: (changeCount: Int, entry: AppEntry?)?

    @MainActor private static func clipboardFileEntry() -> AppEntry? {
        let board = NSPasteboard.general
        if let cache = fileEntryCache, cache.changeCount == board.changeCount {
            return cache.entry
        }
        let entry = PasteboardFiles.urls(on: board).first.map {
            CommandCatalog.makeEntry(.revealInFinder, url: $0, subtitle: $0.path)
        }
        fileEntryCache = (board.changeCount, entry)
        return entry
    }

    private func runningApplication(at selection: Int) -> AppEntry? {
        guard let app = entry(at: selection), app.kind == .application,
            core.runningApps.isRunning(app)
        else { return nil }
        return app
    }

    func perform(_ shortcut: PaletteShortcut, at selection: Int) -> Bool {
        if shortcut == .toggleFavorite { return toggleFavorite(at: selection) }
        if let file = file(at: selection),
            FileSearchActionsMenu.perform(shortcut, result: file, core: core)
        {
            return true
        }
        switch shortcut {
        case .hideFromSearch: return hideFromSearch(at: selection)
        case .quit, .forceQuit: return quit(at: selection, force: shortcut == .forceQuit)
        case .restart: return restart(at: selection)
        case .edit: return editItem(at: selection)
        case .copyPath: return copyQuicklink(at: selection)
        case .copyFile: return copyDeepLink(at: selection)
        case .favoriteSlot(let index): return launchFavorite(at: index)
        case .copyCalculation: return copyCalculation(at: selection)
        case .openInApp, .showDetails:
            guard let meeting = meeting(at: selection) else { return false }
            return MeetingActionsMenu.perform(shortcut, meeting: meeting, core: core)
        default: return false
        }
    }

    private func copyQuicklink(at selection: Int) -> Bool {
        guard let app = entry(at: selection), app.kind == .quicklink,
            let quicklink = quicklink(for: app)
        else { return false }
        core.quicklinkCoordinator.copyQuicklink(id: quicklink.id)
        return true
    }

    private func copyDeepLink(at selection: Int) -> Bool {
        guard let app = entry(at: selection),
            let deepLink = core.launcherCoordinator.deepLink(for: app)
        else { return false }
        core.launcherCoordinator.copyDeepLink(deepLink)
        return true
    }

    private func copyCalculation(at selection: Int) -> Bool {
        guard case .calc(let result) = row(at: selection), result.isActionable else { return false }
        core.calculatorCoordinator.copyCalculationWithExpression(result)
        return true
    }

    /// ⌃⇧Q or ⌃⌥⇧Q — the screen owns the chord, but only a running app has anything to quit.
    private func quit(at selection: Int, force: Bool) -> Bool {
        guard let app = runningApplication(at: selection) else { return false }
        core.launcherCoordinator.quit(app, force: force)
        return true
    }

    /// ⌘R — mirrors the Restart Application row.
    private func restart(at selection: Int) -> Bool {
        guard let app = runningApplication(at: selection) else { return false }
        core.launcherCoordinator.restart(app)
        return true
    }

    private func editItem(at selection: Int) -> Bool {
        guard let entry = entry(at: selection) else { return false }
        switch entry.kind {
        case .quicklink:
            guard let quicklink = quicklink(for: entry) else { return false }
            core.quicklinkCoordinator.editQuicklink(quicklink)
        case .snippet:
            guard let id = StoredSnippet.id(fromEntryID: entry.id),
                let record = core.snippetsStore.record(id: id)
            else { return false }
            core.snippetCoordinator.editSnippet(record)
        case .customCommand:
            guard let command = core.customCommands.command(entryID: entry.id) else { return false }
            core.customCommandCoordinator.editCustomCommand(command)
        default: return false
        }
        return true
    }

    /// The highlight stays in Favorites: the top on add, the neighbour above on remove.
    private func toggleFavorite(at selection: Int) -> Bool {
        guard let row = row(at: selection), row.favoriteKey != nil else { return false }
        let removed = favoriteIndex(of: row)
        switch row {
        case .entry(let entry): favorites.toggle(entry)
        case .file(let file): favorites.toggle(file)
        default: return false
        }
        // A typed query pins no favorites, so nothing moved and the highlight stays.
        guard pinsFavorites else { return true }
        selectFavorite(at: removed.map { $0 - 1 } ?? 0)
        return true
    }

    /// ⌘1–⌘9/⌘0 — launch a favorite by position, in either palette size or idle row.
    private func launchFavorite(at index: Int) -> Bool {
        guard pinnedFavorites.indices.contains(index) else { return false }
        switch pinnedFavorites[index] {
        case .entry(let app):
            core.launcherCoordinator.launch(
                app, searchQuery: vm.pastedText ?? vm.query,
                arguments: core.launcherCoordinator.argumentValues(for: app))
        case .file(let file):
            core.fileSearchCoordinator.open(file)
        }
        return true
    }

    /// ⌥⌘↑/↓ — swap with the neighbouring favorite; the ends of the section have nowhere to go.
    func moveFavorite(_ delta: Int, at selection: Int) -> Bool {
        guard let row = row(at: selection), let index = favoriteIndex(of: row) else { return false }
        let target = index + delta
        guard pinnedFavorites.indices.contains(target) else { return false }
        favorites.exchange(pinnedFavorites[index].key, with: pinnedFavorites[target].key)
        follow(row)
        return true
    }

    /// The ends drop the move they can't run; both rows call back here, never drifting.
    private func favoriteActions(
        for row: Row, at selection: Int
    )
        -> FavoriteActions
    {
        let index = favoriteIndex(of: row)
        return FavoriteActions(
            isFavorite: row.favoriteKey.map(favorites.keys.contains) ?? false,
            canMoveUp: index.map { $0 > 0 } ?? false,
            canMoveDown: index.map { $0 < pinnedFavorites.count - 1 } ?? false,
            toggle: { _ = toggleFavorite(at: selection) },
            move: { _ = moveFavorite($0, at: selection) })
    }

    private func favoriteIndex(of row: Row) -> Int? {
        pinnedFavorites.firstIndex { $0.id == row.id }
    }

    /// ⇧⌘H — the row leaves the list for good, so the highlight takes the place it vacated.
    private func hideFromSearch(at selection: Int) -> Bool {
        guard let app = entry(at: selection), !CommandCatalog.isQueryDriven(app),
            let index = rows.firstIndex(of: .entry(app))
        else { return false }
        // Each editor's Show in root search toggle is the undo, so neither hide is one-way.
        if let id = Quicklink.id(fromEntryID: app.id) {
            core.quicklinkCoordinator.setQuicklinkShowsInRootSearch(false, id: id)
        } else if let id = CustomCommand.id(fromEntryID: app.id) {
            core.customCommandCoordinator.setCustomCommandShowsInRootSearch(false, id: id)
        } else if app.canHideFromSearch {
            visibility.setItemVisible(false, for: app)
        } else {
            return false
        }
        vm.selection = min(max(index, 0), max(rows.count - 2, 0))
        scrollToFollow()
        return true
    }

    /// The list reorders under an action; keep the highlight and the scroll on the row that moved.
    private func follow(_ row: Row) {
        guard let index = reorderedEntryRows().firstIndex(of: row) else { return }
        select(row: index)
    }

    private func selectFavorite(at index: Int) {
        let count = reorderedFavorites(in: reorderedResults()).count
        select(row: min(max(index, 0), max(count - 1, 0)))
    }

    /// Re-read the order the change just invalidated; this warms the key the next render reads.
    private func reorderedResults() -> AppIndex.Results {
        appIndex.orderedResults(
            query: vm.query, visibility: visibility, favorites: favorites, hotKeys: core.hotKeys)
    }

    private func reorderedEntryRows() -> [Row] {
        let ordered = reorderedResults()
        let pinned = reorderedFavorites(in: ordered)
        return pinned.map(Row.init) + ordered.entries.dropFirst(ordered.favoriteCount).map(Row.entry)
    }

    private func reorderedFavorites(in ordered: AppIndex.Results) -> [FavoritesStore.Item] {
        favorites.orderedItems(
            entries: Array(ordered.entries.prefix(ordered.favoriteCount)),
            files: pinsFavorites ? core.fileSearchCoordinator.favoriteFiles : [])
    }

    private func select(row index: Int) {
        vm.selection = index + (leadCard == nil ? 0 : 1)
        scrollToFollow()
    }

    /// The sample `openActions` takes; only an app row can ever carry the running-only actions.
    func isRunning(at selection: Int) -> Bool {
        guard let app = entry(at: selection) else { return false }
        return core.runningApps.isRunning(app)
    }

    func body(selection: Int, scroll: ScrollIntent) -> AnyView {
        AnyView(content(selection: selection, scroll: scroll))
    }

    @ViewBuilder
    private func content(selection: Int, scroll: ScrollIntent) -> some View {
        LauncherList(
            sections: sections,
            isIdleSingleRow: isIdleSingleRow,
            selectedRowID: row(at: selection)?.id,
            scroll: scroll,
            card: leadCard,
            onActivate: { activate(at: $0) },
            onActions: { index in
                vm.selection = index
                openActions()
            },
            onExpandAll: onExpandAll,
            onDropped: { core.paletteCoordinator.dragLanded() }
        )
    }
}

private extension AppEntry.Kind {
    var launcherCategory: LauncherLayout.Category {
        switch self {
        case .application: .apps
        case .systemSettings: .systemSettings
        case .command, .quickAction, .customCommand, .extensionCommand, .quicklink,
            .appleShortcut, .snippet:
            .tools
        case .systemAction, .windowCommand, .windowLayout, .windowRoom:
            .systemActions
        case .meeting: .meetings
        }
    }
}

private extension LauncherLayout.Category {
    var title: String {
        switch self {
        case .apps: String(localized: "Applications")
        case .tools: String(localized: "工具")
        case .systemSettings: String(localized: "System Settings")
        case .systemActions: String(localized: "System Actions")
        case .meetings: String(localized: "Meetings")
        }
    }

    var icon: String {
        switch self {
        case .apps: "square.grid.2x2"
        case .tools: "wrench.and.screwdriver"
        case .systemSettings: "gearshape"
        case .systemActions: "slider.horizontal.3"
        case .meetings: "calendar"
        }
    }
}
