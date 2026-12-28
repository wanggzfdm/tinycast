import Foundation

@main
@MainActor
struct LauncherLayoutTest {
    private static var failures = 0

    private static func check(_ condition: Bool, _ message: String, line: Int = #line) {
        if !condition {
            fputs("FAIL line \(line): \(message)\n", stderr)
            failures += 1
        }
    }

    static func main() {
        // isGridEntry rules
        check(
            LauncherLayout.isGridEntry(
                isFavorite: true, isAppOrSettings: false, hasSubtitle: false, inToolsSection: false),
            "subtitle-free favorite stays in grid")
        check(
            !LauncherLayout.isGridEntry(
                isFavorite: true, isAppOrSettings: false, hasSubtitle: true, inToolsSection: false),
            "favorite with subtitle falls back to list")
        check(
            LauncherLayout.isGridEntry(
                isFavorite: false, isAppOrSettings: true, hasSubtitle: false, inToolsSection: false),
            "subtitle-free app/settings stays in grid")
        check(
            !LauncherLayout.isGridEntry(
                isFavorite: false, isAppOrSettings: true, hasSubtitle: true, inToolsSection: false),
            "app/settings with subtitle falls back to list")
        check(
            !LauncherLayout.isGridEntry(
                isFavorite: true, isAppOrSettings: true, hasSubtitle: false, inToolsSection: true),
            "tools section entries always stay in list")
        check(
            !LauncherLayout.isGridEntry(
                isFavorite: false, isAppOrSettings: false, hasSubtitle: false, inToolsSection: false),
            "non-app non-favorite stays in list")

        // bands partitioning
        check(LauncherLayout.bands(from: []).isEmpty, "empty input produces no bands")
        let mixedFlags = [
            false, // 0: card
            true, true, false, true, // 1..4: favorites (grid, file, grid)
            true, true, true, true, true, true, true, true, // 5..12: apps (8 items, 6 cols)
            false, false, // 13..14: files
            false // 15: fallback
        ]
        let breaks: Set<Int> = [1, 5, 13, 15]
        let bands = LauncherLayout.bands(from: mixedFlags, sectionBreaks: breaks, columns: 6)
        check(
            bands == [
                .init(start: 0, count: 1, kind: .list),
                .init(start: 1, count: 2, kind: .grid(columns: 6)),
                .init(start: 3, count: 1, kind: .list),
                .init(start: 4, count: 1, kind: .grid(columns: 6)),
                .init(start: 5, count: 8, kind: .grid(columns: 6)),
                .init(start: 13, count: 2, kind: .list),
                .init(start: 15, count: 1, kind: .list)
            ],
            "bands split on section breaks and kind flips: \(bands)")

        // Empty/zero-delta guards
        check(LauncherLayout.move(1, axis: .vertical, from: 0, in: [], totalCount: 0) == nil, "empty returns nil")
        check(LauncherLayout.move(0, axis: .horizontal, from: 0, in: bands, totalCount: 16) == nil, "zero delta returns nil")

        // Horizontal movement
        check(LauncherLayout.move(-1, axis: .horizontal, from: 0, in: bands, totalCount: 16) == nil, "list left returns nil")
        check(LauncherLayout.move(1, axis: .horizontal, from: 13, in: bands, totalCount: 16) == nil, "list right returns nil")
        check(LauncherLayout.move(-1, axis: .horizontal, from: 1, in: bands, totalCount: 16) == 1, "grid left clamps at start")
        check(LauncherLayout.move(1, axis: .horizontal, from: 2, in: bands, totalCount: 16) == 2, "grid right clamps at end")
        check(LauncherLayout.move(1, axis: .horizontal, from: 5, in: bands, totalCount: 16) == 6, "grid right advances")

        // Vertical within grid and partial last row
        check(
            LauncherLayout.move(1, axis: .vertical, from: 5, in: bands, totalCount: 16) == 11,
            "grid down moves by column count")
        check(
            LauncherLayout.move(1, axis: .vertical, from: 6, in: bands, totalCount: 16) == 12,
            "grid down hits second row col 1")
        check(
            LauncherLayout.move(1, axis: .vertical, from: 9, in: bands, totalCount: 16) == 12,
            "grid down clamps to partial last row")
        check(
            LauncherLayout.move(-1, axis: .vertical, from: 11, in: bands, totalCount: 16) == 5,
            "grid up moves by column count")

        // Cross-band transitions
        check(
            LauncherLayout.move(1, axis: .vertical, from: 0, in: bands, totalCount: 16) == 1,
            "list down into grid lands at start")
        check(
            LauncherLayout.move(-1, axis: .vertical, from: 3, in: bands, totalCount: 16) == 1,
            "list up into grid lands at last row col 0")
        check(
            LauncherLayout.move(1, axis: .vertical, from: 1, in: bands, totalCount: 16) == 3,
            "grid down into list lands at start")
        check(
            LauncherLayout.move(1, axis: .vertical, from: 11, in: bands, totalCount: 16) == 13,
            "grid last row down into list lands at start")
        check(
            LauncherLayout.move(-1, axis: .vertical, from: 13, in: bands, totalCount: 16) == 11,
            "list up into multi-row grid lands at last row col 0")
        check(
            LauncherLayout.move(-1, axis: .vertical, from: 4, in: bands, totalCount: 16) == 3,
            "grid up into list lands at last item")

        // Grid-to-grid column preservation and clamping
        let twoGrids = LauncherLayout.bands(
            from: Array(repeating: true, count: 16), sectionBreaks: [8], columns: 6)
        check(
            LauncherLayout.move(1, axis: .vertical, from: 7, in: twoGrids, totalCount: 16) == 9,
            "grid to grid down preserves col 1")
        check(
            LauncherLayout.move(1, axis: .vertical, from: 6, in: twoGrids, totalCount: 16) == 8,
            "grid to grid down preserves col 0")
        check(
            LauncherLayout.move(-1, axis: .vertical, from: 9, in: twoGrids, totalCount: 16) == 7,
            "grid to grid up preserves col 1")
        check(
            LauncherLayout.move(-1, axis: .vertical, from: 12, in: twoGrids, totalCount: 16) == 7,
            "grid to grid up clamps missing col")

        // Top and bottom boundary clamping preserves selection
        check(
            LauncherLayout.move(-1, axis: .vertical, from: 0, in: bands, totalCount: 16) == 0,
            "top list clamps")
        check(
            LauncherLayout.move(1, axis: .vertical, from: 15, in: bands, totalCount: 16) == 15,
            "bottom list clamps")
        check(
            LauncherLayout.move(-1, axis: .vertical, from: 3, in: twoGrids, totalCount: 16) == 3,
            "top grid row clamps preserving col")

        // Category usesGrid contract and browseOrder
        check(LauncherLayout.Category.apps.usesGrid, "apps uses grid")
        check(LauncherLayout.Category.systemSettings.usesGrid, "systemSettings uses grid")
        check(!LauncherLayout.Category.tools.usesGrid, "tools uses list")
        check(!LauncherLayout.Category.systemActions.usesGrid, "systemActions uses list")
        check(!LauncherLayout.Category.meetings.usesGrid, "meetings uses list")
        check(
            LauncherLayout.Category.browseOrder == [.apps, .tools, .systemSettings, .systemActions, .meetings],
            "browse order stays stable")

        // categorizedSearchBuckets preserves first-seen order and appends trailing tools
        struct Sample: Equatable {
            let id: String
            let category: LauncherLayout.Category
        }
        let ranked = [
            Sample(id: "s1", category: .systemActions),
            Sample(id: "a1", category: .apps),
            Sample(id: "s2", category: .systemActions),
            Sample(id: "a2", category: .apps)
        ]
        let searchBuckets = LauncherLayout.categorizedSearchBuckets(
            ranked: ranked,
            trailingTools: [Sample(id: "t1", category: .tools)],
            category: \.category)
        check(
            searchBuckets.map(\.category) == [.systemActions, .apps, .tools],
            "search buckets follow first-seen order with trailing tools last")
        check(
            searchBuckets[0].items.map(\.id) == ["s1", "s2"]
                && searchBuckets[1].items.map(\.id) == ["a1", "a2"]
                && searchBuckets[2].items.map(\.id) == ["t1"],
            "search buckets preserve relative item ordering")

        let searchWithExistingTools = LauncherLayout.categorizedSearchBuckets(
            ranked: [Sample(id: "t0", category: .tools), Sample(id: "a1", category: .apps)],
            trailingTools: [Sample(id: "t1", category: .tools)],
            category: \.category)
        check(
            searchWithExistingTools.map(\.category) == [.tools, .apps]
                && searchWithExistingTools[0].items.map(\.id) == ["t0", "t1"],
            "trailing tools merge into existing tools bucket without reordering")

        // categorizedBrowseBuckets uses fixed browseOrder and skips empty buckets
        let browseBuckets = LauncherLayout.categorizedBrowseBuckets(
            entries: [
                Sample(id: "m1", category: .meetings),
                Sample(id: "t1", category: .tools),
                Sample(id: "a1", category: .apps)
            ],
            category: \.category)
        check(
            browseBuckets.map(\.category) == [.apps, .tools, .meetings],
            "browse buckets follow browseOrder and drop empties")

        // Default 8-column grid and idle recommendation limit
        check(LauncherLayout.gridColumns == 8, "default grid columns is 8")
        check(LauncherLayout.idleRecommendationLimit == 8, "default idle recommendation limit is 8")

        // idleRecommendations deduplicates and respects priority and limit
        let idle = LauncherLayout.idleRecommendations(
            favorites: ["f1", "f2"],
            suggestions: ["f2", "s1", "s2", "s3"],
            fallbackEntries: ["s1", "a1", "a2", "a3", "a4"],
            id: { $0 })
        check(
            idle == ["f1", "f2", "s1", "s2", "s3", "a1", "a2", "a3"],
            "idle recommendations prioritize favorites, suggestions, fallbacks up to 8: \(idle)")
        check(
            LauncherLayout.idleRecommendations(
                favorites: ["f1"], suggestions: ["s1"], fallbackEntries: [], limit: 0, id: { $0 }
            ).isEmpty,
            "zero limit produces no idle recommendations")

        // bands(fromSections:) defaults to LauncherLayout.gridColumns (8)
        let defaultSectionBands = LauncherLayout.bands(fromSections: [(count: 4, isGrid: true)])
        check(
            defaultSectionBands == [.init(start: 0, count: 4, kind: .grid(columns: 8))],
            "bands(fromSections:) defaults to 8 columns: \(defaultSectionBands)")

        // bands(fromSections:) skips empty sections and aligns homogeneous offsets
        let sectionBands = LauncherLayout.bands(
            fromSections: [
                (count: 2, isGrid: true),
                (count: 0, isGrid: false),
                (count: 3, isGrid: false),
                (count: 4, isGrid: true)
            ],
            columns: 6)
        check(
            sectionBands == [
                .init(start: 0, count: 2, kind: .grid(columns: 6)),
                .init(start: 2, count: 3, kind: .list),
                .init(start: 5, count: 4, kind: .grid(columns: 6))
            ],
            "bands(fromSections:) skips empties and offsets sequentially: \(sectionBands)")

        if failures > 0 { exit(1) }
        print("launcher-layout-test: all checks passed")
    }
}
