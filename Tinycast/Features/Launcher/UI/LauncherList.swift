import SwiftUI

struct LauncherSection: Identifiable {
    enum Style: Equatable {
        case card
        case grid
        case list
    }

    struct Item: Identifiable {
        let id: String
        let row: LauncherScreen.Row
        let flatIndex: Int
        let favoriteSlot: Character?
    }

    let id: String
    let title: String
    let icon: String
    let style: Style
    let showsCount: Bool
    let configure: (() -> Void)?
    let configureHelp: String?
    let items: [Item]
}

struct LauncherList: View {

    @Environment(\.metrics) private var metrics
    @Environment(RunningAppsMonitor.self) private var runningApps
    let sections: [LauncherSection]
    let isIdleSingleRow: Bool
    /// The flat row id the screen has selected, not an entry id: a fallback can repeat a result.
    let selectedRowID: String?
    /// Changes only when the list should scroll, so mouse selection never yanks it.
    let scroll: ScrollIntent
    /// The card at flat index 0, when one leads. At most one ever does.
    var card: LeadCard?
    let onActivate: (Int) -> Void
    let onActions: (Int) -> Void
    let onExpandAll: () -> Void
    let onDropped: () -> Void

    /// Calc answers a typed query and the card an empty one, so only one ever leads.
    enum LeadCard: Equatable {
        case calc(CalcResult)
        case meeting(MeetingEvent, now: Date)
        case color(ColorValue)

        var sectionTitle: String {
            switch self {
            case .calc: return String(localized: "Calculator")
            case .meeting: return String(localized: "Meeting")
            case .color: return String(localized: "Color")
            }
        }

        var icon: String {
            switch self {
            case .calc: return "function"
            case .meeting: return "calendar"
            case .color: return "paintpalette"
            }
        }

        var rowID: String {
            switch self {
            case .calc: return "calc-card"
            case .meeting: return "meeting-card"
            case .color: return "color-card"
            }
        }
    }

    private var firstRowSelected: Bool {
        guard let firstID = sections.first?.items.first?.id else { return false }
        return selectedRowID == firstID
    }

    var body: some View {
        Group {
            if sections.isEmpty {
                EmptyResults(text: String(localized: "No apps found"))
            } else if isIdleSingleRow, let section = sections.first {
                VStack(spacing: 0) {
                    SectionHeader(
                        title: section.title, isFirst: true, icon: section.icon,
                        trailingTitle: String(localized: "Show All"),
                        trailingShortcut: "↓",
                        onTrailingAction: onExpandAll)
                    AppGridRow(
                        tiles: tiles(for: section),
                        columns: LauncherLayout.gridColumns,
                        selectedRowID: selectedRowID,
                        running: { runningApps.isRunning($0) },
                        dragFor: { drag(for: $0) })
                        .padding(.vertical, 2)
                }
                .padding(.horizontal, metrics.spacing.md)
                .padding(.top, metrics.spacing.xxs)
                .padding(.bottom, metrics.spacing.lg)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(sections.enumerated()), id: \.element.id) { index, section in
                                SectionHeader(
                                    title: section.title,
                                    isFirst: index == 0,
                                    icon: section.icon,
                                    count: section.showsCount ? section.items.count : nil,
                                    showsTopDivider: index > 0,
                                    configure: section.configure,
                                    configureHelp: section.configureHelp ?? String(localized: "Configure…"))
                                sectionBody(section)
                            }
                        }
                        .padding(.horizontal, metrics.spacing.md)
                        .padding(.top, metrics.spacing.xs)
                        .padding(.bottom, metrics.spacing.md)
                        .hideNativeScrollers()
                        .scrollOriginAnchor()
                    }
                    .edgeDissolve()
                    .thinScrollbar()
                    // Snap to the origin on the first row so its header shows too.
                    .scrollFollowsSelection(
                        scroll, row: selectedRowID, atOrigin: firstRowSelected, proxy: proxy)
                }
            }
        }
    }

    @ViewBuilder
    private func sectionBody(_ section: LauncherSection) -> some View {
        switch section.style {
        case .card:
            if let card, let item = section.items.first {
                let selected = item.id == selectedRowID
                LeadCardView(card: card, selected: selected)
                    .contentShape(Rectangle())
                    .onTapGesture { onActivate(item.flatIndex) }
                    .onRightClick { onActions(item.flatIndex) }
                    .padding(.bottom, metrics.spacing.xs)
                    .selectionFrame(selected)
            }
        case .grid:
            ForEach(tileRows(for: section)) { row in
                AppGridRow(
                    tiles: row.tiles,
                    columns: LauncherLayout.gridColumns,
                    selectedRowID: selectedRowID,
                    running: { runningApps.isRunning($0) },
                    dragFor: { drag(for: $0) })
                    .padding(.top, row.index == 0 ? metrics.spacing.xs : metrics.spacing.xs / 2)
                    .padding(.bottom, row.isLast ? metrics.spacing.xs : metrics.spacing.xs / 2)
            }
        case .list:
            ForEach(section.items) { item in
                listRow(item)
            }
        }
    }

    @ViewBuilder
    private func listRow(_ item: LauncherSection.Item) -> some View {
        let selected = item.id == selectedRowID
        switch item.row {
        case .entry(let app):
            AppRow(
                app: app, selected: selected,
                running: runningApps.isRunning(app), slot: item.favoriteSlot
            )
            .contentShape(Rectangle())
            .onRowTap(drag: drag(for: app)) { onActivate(item.flatIndex) }
            .onRightClick { onActions(item.flatIndex) }
            .selectionFrame(selected)
        case .file(let result):
            FileSearchRow(
                result: result, selected: selected,
                showsLocation: true, slot: item.favoriteSlot
            )
            .contentShape(Rectangle())
            .onRowTap(drag: result.rowDrag(dropped: onDropped)) { onActivate(item.flatIndex) }
            .onRightClick { onActions(item.flatIndex) }
            .selectionFrame(selected)
        case .fallback(_, let app):
            AppRow(app: app, selected: selected, running: false, slot: nil)
                .contentShape(Rectangle())
                .onTapGesture { onActivate(item.flatIndex) }
                .onRightClick { onActions(item.flatIndex) }
                .selectionFrame(selected)
        case .calc, .meeting, .color:
            EmptyView()
        }
    }

    private struct TileRow: Identifiable {
        let id: String
        let index: Int
        let isLast: Bool
        let tiles: [AppGridRow.Tile]
    }

    private func tileRows(for section: LauncherSection) -> [TileRow] {
        let allTiles = tiles(for: section)
        let columns = max(LauncherLayout.gridColumns, 1)
        let rowCount = (allTiles.count + columns - 1) / columns
        guard rowCount > 0 else { return [] }
        return (0..<rowCount).map { rowIndex in
            let start = rowIndex * columns
            let end = min(start + columns, allTiles.count)
            return TileRow(
                id: "\(section.id)-row-\(rowIndex)",
                index: rowIndex,
                isLast: rowIndex == rowCount - 1,
                tiles: Array(allTiles[start..<end]))
        }
    }

    private func tiles(for section: LauncherSection) -> [AppGridRow.Tile] {
        section.items.compactMap { item in
            guard case .entry(let app) = item.row else { return nil }
            return AppGridRow.Tile(
                id: item.id,
                app: app,
                slot: item.favoriteSlot,
                activate: { onActivate(item.flatIndex) },
                actions: { onActions(item.flatIndex) })
        }
    }

    /// Cache-only icon: the row holds its own smaller bitmap, and a decode would stall the drag.
    private func drag(for app: AppEntry) -> RowDrag? {
        guard app.canDragOut else { return nil }
        return RowDrag(
            item: { .file(app.url, image: IconCache.cached(app.iconSource, fileURL: app.url)) },
            dropped: onDropped)
    }
}

/// Draws whichever card leads; each feature still owns how its own card looks.
private struct LeadCardView: View {
    let card: LauncherList.LeadCard
    let selected: Bool

    var body: some View {
        switch card {
        case .calc(let result):
            CalculatorCard(result: result, selected: selected)
        case .meeting(let meeting, let now):
            MeetingCard(meeting: meeting, now: now, selected: selected)
        case .color(let color):
            ColorCard(color: color, selected: selected)
        }
    }
}

private struct AppRow: View {

    @Environment(\.metrics) private var metrics
    let app: AppEntry
    let selected: Bool
    let running: Bool
    /// This row's ⌘-digit, or nil for a row no chord launches.
    let slot: Character?
    /// Observed so a hotkey set/cleared in Settings re-renders the row's keycaps immediately.
    @Environment(HotKeyManager.self) private var hotKeys
    /// Observed for the same reason: an alias edit re-renders the row's badge at once.
    @Environment(AliasStore.self) private var aliases
    /// Observed here rather than up in the list, so a ⌘ press re-renders rows and not the palette.
    @Environment(PaletteState.self) private var palette
    @State private var hovered = false

    /// Selection wins over hover when a row is both; otherwise hover shows its fainter layer.
    private var fill: Color {
        if selected { return Theme.Colors.selection }
        if hovered { return Theme.Colors.rowHover }
        return .clear
    }

    private var shortcutCaps: [String]? {
        guard let action = app.hotKeyAction else { return nil }
        return hotKeys.binding(for: action)?.keycaps
    }

    var body: some View {
        HStack(spacing: metrics.spacing.lg) {
            AppIconView(app: app, pointSize: metrics.size.resultRowIcon)
                .frame(width: metrics.size.resultRowIcon, height: metrics.size.resultRowIcon)
                .overlay(alignment: .bottom) {
                    if running {
                        Circle()
                            .fill(.secondary)
                            .frame(width: 3, height: 3)
                            .offset(y: 3)
                    }
                }
            if app.kind == .meeting {
                MeetingEntryContent(entryID: app.id) { meeting, _ in
                    CalendarBar(color: meeting.calendarColor)
                }
            }
            Text(app.name)
                .font(metrics.typography.rowTitle)
                .lineLimit(1)
            if let subtitle = app.subtitle {
                Text(subtitle)
                    .font(metrics.typography.rowTrailing)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let alias = aliases.alias(for: app.preferenceKey) {
                Text(alias)
                    .font(metrics.typography.rowTrailing)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, metrics.spacing.sm)
                    .padding(.vertical, metrics.spacing.xxs)
                    .background(
                        RoundedRectangle(cornerRadius: metrics.radius.menu, style: .continuous)
                            .fill(Theme.Colors.controlSurface))
            }
            if let caps = shortcutCaps {
                HStack(spacing: metrics.spacing.xxs) {
                    ForEach(Array(caps.enumerated()), id: \.offset) { _, cap in
                        KeyCapChip(text: cap, style: .outline)
                    }
                }
            }
            Spacer()
            if let refresh = app.backgroundRefresh {
                ExtensionRefreshIndicator(state: refresh)
                    .font(metrics.typography.rowTrailing)
            }
            if let slot, palette.commandHeld {
                HStack(spacing: metrics.spacing.xxs) {
                    KeyCapChip(text: "⌘", style: .outline)
                    KeyCapChip(text: String(slot), style: .outline)
                }
            } else if app.kind == .meeting {
                MeetingEntryContent(entryID: app.id) { MeetingTiming(meeting: $0, now: $1) }
            } else {
                Text(app.kindLabel)
                    .font(metrics.typography.rowTrailing)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, metrics.spacing.md)
        .padding(.vertical, metrics.spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous)
                .fill(fill)
                .overlay(
                    RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous)
                        .fill(selected ? Color.accentColor.opacity(0.08) : .clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous)
                .strokeBorder(selected ? Color.accentColor.opacity(0.45) : .clear, lineWidth: 1)
        )
        .armedHover($hovered)
    }
}

/// One virtualized row of grid tiles directly inside `LazyVStack`, avoiding eager `LazyVGrid`.
private struct AppGridRow: View {

    struct Tile: Identifiable {
        let id: String
        let app: AppEntry
        let slot: Character?
        let activate: () -> Void
        let actions: () -> Void
    }

    @Environment(\.metrics) private var metrics
    let tiles: [Tile]
    let columns: Int
    let selectedRowID: String?
    let running: (AppEntry) -> Bool
    let dragFor: (AppEntry) -> RowDrag?

    var body: some View {
        HStack(spacing: metrics.spacing.xs) {
            ForEach(tiles) { tile in
                let selected = tile.id == selectedRowID
                AppTile(
                    app: tile.app, slot: tile.slot,
                    selected: selected,
                    running: running(tile.app),
                    drag: dragFor(tile.app),
                    onActivate: tile.activate,
                    onActions: tile.actions)
                    .frame(maxWidth: .infinity)
                    .id(tile.id)
                    .selectionFrame(selected)
            }
            ForEach(0..<max(0, columns - tiles.count), id: \.self) { _ in
                Color.clear
                    .frame(maxWidth: .infinity)
                    .allowsHitTesting(false)
            }
        }
    }
}

private struct AppTile: View {

    @Environment(\.metrics) private var metrics
    let app: AppEntry
    let slot: Character?
    let selected: Bool
    let running: Bool
    let drag: RowDrag?
    let onActivate: () -> Void
    let onActions: () -> Void

    @Environment(PaletteState.self) private var palette
    @State private var hovered = false

    private var fill: Color {
        if selected { return Theme.Colors.selection }
        if hovered { return Theme.Colors.rowHover }
        return .clear
    }

    var body: some View {
        VStack(spacing: metrics.spacing.xs) {
            AppIconView(app: app, pointSize: 36)
                .frame(width: 36, height: 36)
            Text(app.name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(selected ? Theme.Colors.textPrimary : Theme.Colors.textPrimary.opacity(0.92))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
        }
        .padding(.top, 7)
        .padding(.bottom, 6)
        .padding(.horizontal, 4)
        .background(
            RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous)
                .fill(fill)
                .overlay(
                    RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous)
                        .fill(selected ? Color.accentColor.opacity(0.10) : .clear)
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: metrics.radius.row, style: .continuous)
                .strokeBorder(selected ? Color.accentColor.opacity(0.48) : .clear, lineWidth: 1)
        )
        .overlay(alignment: .topTrailing) {
            if let slot, palette.commandHeld {
                HStack(spacing: 1) {
                    KeyCapChip(text: "⌘", style: .outline, scale: .compact)
                    KeyCapChip(text: String(slot), style: .outline, scale: .compact)
                }
                .padding(4)
                .allowsHitTesting(false)
            }
        }
        .overlay(alignment: .bottom) {
            if running {
                Capsule()
                    .fill(selected ? Color.accentColor : Theme.Colors.textSecondary)
                    .frame(width: 8, height: 2)
                    .padding(.bottom, 2)
                    .allowsHitTesting(false)
            }
        }
        .scaleEffect(selected ? 1.015 : (hovered ? 1.01 : 1.0))
        .animation(Motion.isEnabled ? .easeOut(duration: 0.12) : nil, value: selected)
        .animation(Motion.isEnabled ? .easeOut(duration: 0.12) : nil, value: hovered)
        .contentShape(Rectangle())
        .onRowTap(drag: drag, perform: onActivate)
        .onRightClick(perform: onActions)
        .armedHover($hovered)
    }
}
