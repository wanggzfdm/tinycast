# Fork Ledger

This project is detached from `abue-ammar/tinycast`. It no longer tracks or syncs upstream:
the last shared ancestor is `b75aa5a1`, and upstream has since moved to a different layout
(local Swift packages, a native extension host, Swift Testing) that this tree does not follow.
`origin` (`wanggzfdm/tinycast`) is the only remote and `main` is the only line of development.

This ledger records what this tree changed relative to that ancestor and why. Keep it updated
when one of these areas changes.

## What the fork carries

1. **No Dev channel, no software update** — `project.yml` has no Debug overrides
   (`Tinycast.app` / `com.tinycast.app` at every configuration) and the check-for-updates
   command, settings and `UpdateCoordinator` wiring are deleted. Never restore either: builds
   install straight into `/Applications` (see `docs/development.md`), and updates come from git.
2. **JSON tool** — `Features/JSON/` (strict RFC 8259 `JSONParser`/`JSONSerializer` preserving
   key order & 64-bit integer precision, `JSONRepair`, smart paste `JSONImport` for escaped
   JSON/URL params/XML/YAML/relaxed JSON, `JSONConverters` for TypeScript/Swift Codable/YAML/XML/
   URL Query, `JSONValueTreeNode` with JSONPath copy, `JSONDocumentStats`, upgraded
   `JSONSyntaxEditor` with safe folding/auto-indent/bracket matching/word wrap, `JSONTreeView`,
   collapsible Find bar, JS filter via JavaScriptCore, Open/Save files, and window-scoped
   shortcuts) plus its seams: `PaletteMode.jsonTool`, `PaletteState.jsonToolText`,
   `LauncherCoordinator` navigation, `CommandID.jsonFormatter`, a `RootPaletteView` screen case,
   and downward-only expansion in `PaletteWindowController.positionPanel` (same `panelWidth` as
   the launcher, expanding down to ~620pt clamped to screen bounds; detached `⌘D` window stays
   960×700).
3. **Paste chip + content matching** — `PasteToChipInterceptor` and `PastedTextChip` in
   `RootPaletteView`, `PaletteState.pastedText`, `ClipboardAutofillPolicy` (5-minute
   freshness), and `CommandCatalog.contentMatches` (path → Finder/terminal/editor rows, JSON →
   formatter, timer/Pomodoro drafts, translate, Big Bang, reminder, plus the clipboard-file row).
   `PathOpenTarget` auto-detects terminals (Ghostty, iTerm2, Warp, WezTerm, Kitty, Terminal at
   `/System/Applications/Utilities/Terminal.app`) with properly escaped AppleScript and
   installed editors (Cursor, VS Code, Antigravity, Zed, Windsurf, Trae, Sublime Text,
   IntelliJ IDEA, OpenIDEA, Xcode, Typora) filtered by folder/extension. `LauncherScreen`
   inserts these rows after the favorites slice and passes `pastedText` as the activation query.
4. **Idle 1-row recommendation & categorized launcher** — `LauncherLayout`
   (`Features/Launcher/Model/LauncherLayout.swift`) defines `Category` (`.apps`, `.tools`,
   `.systemSettings`, `.systemActions`, `.meetings`), `categorizedSearchBuckets`,
   `categorizedBrowseBuckets`, `idleRecommendations` (limit 8: favorites → suggestions → apps),
   and `bands(fromSections:)` (8-column grid). `PaletteCoordinator` exposes 3-state
   `PalettePresentation` (`.collapsed`, `.idle`, `.expanded`): opening the empty launcher (with
   no compact mode, pasted chip, or leading meeting card) shows a slim bottom-bar-free panel
   (`~162pt` tall at standard scale) with a single non-scrolling row of 8 compact recommendations
   and a `Show All ↓` toggle, then expands downward (revealing the bottom bar) on typing, `↓`,
   clipboard autofill, or click into homogeneous sections (with section icons, counts, and
   hairline dividers). `LauncherScreen` builds `[LauncherSection]` once as the single source of
   truth shared with `LauncherList`. The original renders vertical rows with no grid navigation.
5. **Chinese apps and commands** — `BundleLocalization.scriptForms` maximizes a region-only
   tag (zh-CN → zh-Hans) so `zh-Hans.lproj` names are indexed; the launcher therefore
   displays and matches 微信-style names. Also: `.bundle(path:)` real-app icons for the
   Finder/Terminal rows, and localization entries for the three newer command names.
6. **Palette chrome & polish** — `PaletteScreen.toolTitle` and `PaletteScreen.toolIcon`
   (both default `nil` in the protocol declaration so `any PaletteScreen` dispatches dynamically)
   dock a refined ZTools-style pill (`ToolTitleBar`: 28pt bordered capsule, 20×20 symbol badge,
   13.5pt title, ✕) where the search field sits. `RootPaletteView` adds a 1pt outer rim stroke,
   header hairline divider and bottom breathing room, clear-search button, proportional capsule
   `PastedTextChip` (with Backspace dismiss in `PaletteWindowController.onBareBackspace` and
   compact missing-path badge), subtle entrance settle animation, and bottom bar selection
   summary via `PaletteScreen.footerSummary(at:)`. `PaletteWindowController` fades in on show
   (keeping synchronous `orderOut` on hide) and animates frame transitions across `.collapsed`,
   `.idle`, and `.expanded` presentations when visible. `PaletteCoordinator` evaluates clipboard
   autofill before `windowController.show()` so pasted text opens directly at `.expanded` height.
7. **Toolchain compatibility** — `HyperKeyEngine` spells out the init that Xcode 27's
   memberwise rules no longer need, so one source compiles on Xcode 26 and 27. Drop this when
   the repo requires Xcode 27 everywhere.
8. **Web calendar** — `Features/WebTool/` renders `toy.lion1ou.tech/calendar` (the URL is
   user-specific, see `WebToolCoordinator.calendarURL`) in a retained `WKWebView` with a
   persistent data store. The `webCalendar` command opens it as a `.webTool` palette mode —
   tool pill on top, page below, keeping the launcher's `panelWidth` and expanding downward to
   ~620pt (clamped to screen bounds; detached `⌘D` window stays independent). Both tool screens mount
   `ToolEscapePopper` (in `WebToolScreen.swift`), a local Escape monitor that pops to the
   launcher before the page or editor swallows the key. The coordinator also carries an
   unused standalone-window path (`show(url:)`) for a later surface.
9. **Deep-link consent** — `DeepLinkConsentPolicy` classes the fork's own commands
   (`.jsonFormatter`, `.openInTerminal`, `.revealInFinder`, `.openInEditor`, `.webCalendar`,
   `.createFile`, `.createFolder`, `.createReminder`, `.bigBang`, `.startTimer`,
   `.startPomodoro`) and never references the deleted `.checkForUpdates`.
10. **Clipboard horizontal cards** — `ClipboardCardsView` / `ClipboardCard` render a horizontal
    card strip with Retina out-of-process thumbnails (`ClipboardTextWorker.executable`), source
    app icons, `⌘1`–`⌘9` pinned slot badges, off-main image/file metadata (dimensions, byte size,
    parent folder), and hover quick actions (Copy, Pin/Unpin, OCR Extract Text).
11. **BigBang & Translation HUD** — `Features/BigBang/` and `TranslationHUDView` add
    hover-to-pause HUD dwell (`HUDPresenter.setHovered`), Light-mode `Theme.Colors` tokens,
    source/translation speech, header Split/Copy/Dismiss buttons, in-place re-seeding on
    `BigBangCoordinator.source`, task-cancelled/generation-guarded translation, double-click
    single-word translation, keyboard shortcuts (`⌘↵`, `⌘A`, `⌘C`, `Esc`), and quick actions
    (Copy Selected, Search Web, Add Reminder via shared `AppCore.addReminder`, Ask Quick AI).
    Pills are `Equatable` with one fixed font weight (selection never reflows the flow layout),
    select on the click itself (`clickCount == 2` translates, no paired double-tap recognizer),
    report frames through `onGeometryChange` into a non-observed `PillFrameIndex`, and the IPA
    lookup follows the translation instead of gating it. Tier-1 additions (`BigBangComponents`):
    inline offline macOS dictionary lookup via `DictionaryService` (in the same scroll card as
    the translation, with Open in Dictionary and Copy Definition actions), `NSDataDetector` +
    `NLTagger` entity recognition (`BigBangEntityBar` + contextual quick action + tinted pills,
    atomic URL/email/phone coalescing in word mode, calendar creation gated by
    `CalendarCoordinator`'s consent check), CJK pinyin ruby toggle, and Word/Char/Sentence
    granularity switching.
12. **Lightweight timer & Pomodoro** — `Features/Timer/` (`CountdownDraft`, `CountdownSession`,
    `TimerCoordinator`, `TimerMenuBarItem`) plus `TimerDoneHUDView` parses durations (`25m 喝水`,
    `1h30m`, `1小时30分`, `timer 15:30`, `15:30 开会`, `pomodoro`, `番茄 休息`) while rejecting
    Calculator conversions and bare clock times, shows a dynamic `MenuBarExtra` countdown only
    while active, and pops an interactive completion HUD (`5m Break`, `+5m`, `Restart`, `Done`).
