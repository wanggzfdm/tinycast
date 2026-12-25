import Foundation

/// Pure layout and 2D navigation rules shared by `LauncherList` and `LauncherScreen`.
enum LauncherLayout {
    static let gridColumns = 6
    static let idleRecommendationLimit = 6

    enum Category: Hashable, Sendable, CaseIterable {
        case apps
        case tools
        case systemSettings
        case systemActions
        case meetings

        var usesGrid: Bool {
            switch self {
            case .apps, .systemSettings: true
            case .tools, .systemActions, .meetings: false
            }
        }

        static let browseOrder: [Category] = [.apps, .tools, .systemSettings, .systemActions, .meetings]
    }

    struct Bucket<Item> {
        let category: Category
        let items: [Item]
    }

    enum Axis: Equatable, Sendable {
        case horizontal
        case vertical
    }

    enum BandKind: Equatable, Sendable {
        case grid(columns: Int)
        case list
    }

    struct Band: Equatable, Sendable {
        let start: Int
        let count: Int
        let kind: BandKind
    }

    /// Subtitle-free favorites, apps, and settings form grids; all else stays full-width.
    static func isGridEntry(
        isFavorite: Bool, isAppOrSettings: Bool, hasSubtitle: Bool, inToolsSection: Bool
    ) -> Bool {
        if hasSubtitle || inToolsSection { return false }
        return isFavorite || isAppOrSettings
    }

    /// Partition ranked search results by first-seen category; trailing tools never steal rank 0.
    static func categorizedSearchBuckets<Item>(
        ranked: [Item], trailingTools: [Item] = [], category: (Item) -> Category
    ) -> [Bucket<Item>] {
        var order: [Category] = []
        var grouped: [Category: [Item]] = [:]
        for item in ranked {
            let cat = category(item)
            if grouped[cat] == nil { order.append(cat) }
            grouped[cat, default: []].append(item)
        }
        if !trailingTools.isEmpty {
            if grouped[.tools] == nil { order.append(.tools) }
            grouped[.tools, default: []].append(contentsOf: trailingTools)
        }
        return order.compactMap { cat in
            guard let items = grouped[cat], !items.isEmpty else { return nil }
            return Bucket(category: cat, items: items)
        }
    }

    /// Group browse entries into homogeneous buckets in fixed `Category.browseOrder`.
    static func categorizedBrowseBuckets<Item>(
        entries: [Item], category: (Item) -> Category
    ) -> [Bucket<Item>] {
        var grouped: [Category: [Item]] = [:]
        for entry in entries {
            grouped[category(entry), default: []].append(entry)
        }
        return Category.browseOrder.compactMap { cat in
            guard let items = grouped[cat], !items.isEmpty else { return nil }
            return Bucket(category: cat, items: items)
        }
    }

    /// Pick up to `limit` unique idle recommendations: favorites, suggestions, then fallbacks.
    static func idleRecommendations<Item, ID: Hashable>(
        favorites: [Item], suggestions: [Item], fallbackEntries: [Item],
        limit: Int = idleRecommendationLimit, id: (Item) -> ID
    ) -> [Item] {
        guard limit > 0 else { return [] }
        var seen = Set<ID>()
        var result: [Item] = []
        result.reserveCapacity(limit)
        for pool in [favorites, suggestions, fallbackEntries] {
            for item in pool {
                guard seen.insert(id(item)).inserted else { continue }
                result.append(item)
                if result.count == limit { return result }
            }
        }
        return result
    }

    /// Build sequential navigation bands directly from homogeneous section descriptors.
    static func bands(
        fromSections sections: [(count: Int, isGrid: Bool)], columns: Int = gridColumns
    ) -> [Band] {
        let cols = max(columns, 1)
        var result: [Band] = []
        var start = 0
        for section in sections where section.count > 0 {
            result.append(
                Band(start: start, count: section.count, kind: section.isGrid ? .grid(columns: cols) : .list))
            start += section.count
        }
        return result
    }

    /// Partition flat row indices into contiguous grid/list bands split at breaks or kind flips.
    static func bands(
        from isGrid: [Bool], sectionBreaks: Set<Int> = [], columns: Int = gridColumns
    ) -> [Band] {
        guard !isGrid.isEmpty else { return [] }
        let cols = max(columns, 1)
        var result: [Band] = []
        var start = 0
        var currentKind: BandKind = isGrid[0] ? .grid(columns: cols) : .list
        for index in 1..<isGrid.count {
            let nextKind: BandKind = isGrid[index] ? .grid(columns: cols) : .list
            if sectionBreaks.contains(index) || nextKind != currentKind {
                result.append(Band(start: start, count: index - start, kind: currentKind))
                start = index
                currentKind = nextKind
            }
        }
        result.append(Band(start: start, count: isGrid.count - start, kind: currentKind))
        return result
    }

    /// Resolve arrow movement across mixed grid and list bands, returning nil to yield to caller.
    static func move(
        _ delta: Int, axis: Axis, from selection: Int, in bands: [Band], totalCount: Int
    ) -> Int? {
        guard totalCount > 0, delta != 0 else { return nil }
        guard let bandIndex = bands.firstIndex(where: {
            selection >= $0.start && selection < $0.start + $0.count
        }) else {
            guard axis == .vertical else { return nil }
            return min(max(selection + delta, 0), totalCount - 1)
        }
        let band = bands[bandIndex]
        let local = selection - band.start
        switch (band.kind, axis) {
        case (.list, .horizontal):
            return nil
        case (.grid, .horizontal):
            return band.start + min(max(local + delta, 0), band.count - 1)
        case (.list, .vertical):
            if delta > 0 {
                if local + 1 < band.count { return selection + 1 }
                guard bandIndex + 1 < bands.count else { return selection }
                return bands[bandIndex + 1].start
            } else {
                if local - 1 >= 0 { return selection - 1 }
                guard bandIndex > 0 else { return selection }
                let prev = bands[bandIndex - 1]
                switch prev.kind {
                case .list:
                    return prev.start + prev.count - 1
                case .grid(let cols):
                    let safeCols = max(cols, 1)
                    let lastRowStart = ((prev.count - 1) / safeCols) * safeCols
                    return prev.start + lastRowStart
                }
            }
        case (.grid(let cols), .vertical):
            let safeCols = max(cols, 1)
            let col = local % safeCols
            if delta > 0 {
                let nextLocal = local + safeCols
                if nextLocal < band.count { return band.start + nextLocal }
                if local / safeCols < (band.count - 1) / safeCols {
                    return band.start + band.count - 1
                }
                guard bandIndex + 1 < bands.count else { return selection }
                let next = bands[bandIndex + 1]
                switch next.kind {
                case .list:
                    return next.start
                case .grid:
                    return next.start + min(col, next.count - 1)
                }
            } else {
                if local - safeCols >= 0 { return band.start + local - safeCols }
                guard bandIndex > 0 else { return selection }
                let prev = bands[bandIndex - 1]
                switch prev.kind {
                case .list:
                    return prev.start + prev.count - 1
                case .grid(let prevCols):
                    let safePrevCols = max(prevCols, 1)
                    let lastRowStart = ((prev.count - 1) / safePrevCols) * safePrevCols
                    return prev.start + min(lastRowStart + col, prev.count - 1)
                }
            }
        }
    }
}
