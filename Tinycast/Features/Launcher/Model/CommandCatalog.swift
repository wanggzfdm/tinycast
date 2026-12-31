import Foundation

enum CommandCatalog {
    /// Sorted by name for the `AppIndex` invariant; the URL is a placeholder.
    nonisolated static let all: [AppEntry] =
        CommandID.allCases
        .filter { !$0.isQueryDriven }
        .map { makeEntry($0) }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

    nonisolated static func entries(ownedBy owner: SettingsTab) -> [AppEntry] {
        owner.ownedCommands.map { makeEntry($0) }
    }

    private static let openInEditorPrefix = "command:open-in-editor:"

    static func command(for entry: AppEntry) -> CommandID? {
        if entry.id.hasPrefix(openInEditorPrefix) { return .openInEditor }
        return CommandID(rawValue: entry.id)
    }

    /// From the catalog, not `AppIndex`: a disabled feature's command is absent from the index.
    static func entry(for command: CommandID) -> AppEntry? {
        all.first { $0.id == command.rawValue }
    }

    /// A query-driven row answers one query, so learning or pinning it would misrank a URL.
    static func isQueryDriven(_ entry: AppEntry) -> Bool {
        command(for: entry)?.isQueryDriven ?? false
    }

    /// The row a typed web address earns; unlike a catalog entry, its URL is the real destination.
    static func openInBrowser(for query: String) -> AppEntry? {
        guard case .web(let url)? = QuicklinkDestination.detect(query) else { return nil }
        return makeEntry(.openInBrowser, url: url, subtitle: String(localized: "URL"))
    }

    static func contentMatches(for query: String, pasted: Bool = false) -> [AppEntry] {
        let path = expandedPath(query)
        var matches: [AppEntry] = []
        if !path.isEmpty, FileManager.default.fileExists(atPath: path) {
            var isDirectory: ObjCBool = false
            FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory)
            // A folder earns both a terminal and a Finder row; a file only Finder.
            if isDirectory.boolValue, let terminal = openInTerminal(for: path) {
                matches.append(terminal)
            }
            if let finder = revealInFinder(for: path) { matches.append(finder) }
            matches.append(contentsOf: openInEditors(for: path, isDirectory: isDirectory.boolValue))
            // Clipboard text is an explicit one-shot input, so even a path translates;
            // a typed path stays path-only, or every keystroke prefix would add noise.
            if pasted, let translate = translateRow(for: query, allowingPath: true) {
                matches.append(translate)
            }
            return matches
        }
        if let json = jsonFormatter(for: query) { return [json] }
        if let timer = timerRow(for: query) { matches.append(timer) }
        if let translate = translateRow(for: query) { matches.append(translate) }
        if let bigBang = bigBangRow(for: query) { matches.append(bigBang) }
        if let reminder = reminder(for: query) { matches.append(reminder) }
        return matches
    }

    private static func expandedPath(_ query: String) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("/") || trimmed == "~" || trimmed.hasPrefix("~/") else {
            return ""
        }
        return NSString(string: trimmed).expandingTildeInPath
    }

    private static func openInTerminal(for path: String) -> AppEntry? {
        guard let terminal = PathOpenTarget.preferredTerminal() else { return nil }
        let title = String(localized: "Open in \(terminal.name)")
        return AppEntry(
            id: CommandID.openInTerminal.rawValue,
            name: title,
            url: URL(fileURLWithPath: path),
            bundleID: nil,
            kind: .command,
            subtitle: path,
            alternateTitles: [CommandID.openInTerminal.englishName, "Open in \(terminal.name)"],
            iconOverride: .bundle(path: terminal.appPath))
    }

    private static func revealInFinder(for path: String) -> AppEntry? {
        makeEntry(.revealInFinder, url: URL(fileURLWithPath: path), subtitle: path)
    }

    private static func openInEditors(for path: String, isDirectory: Bool) -> [AppEntry] {
        PathOpenTarget.installedEditors(forPath: path, isDirectory: isDirectory).map { editor in
            let title = String(localized: "Open in \(editor.name)")
            return AppEntry(
                id: openInEditorPrefix + editor.id,
                name: title,
                url: editorURL(path: path, appPath: editor.appPath),
                bundleID: nil,
                kind: .command,
                subtitle: path,
                alternateTitles: ["Open in \(editor.name)", editor.name],
                iconOverride: .bundle(path: editor.appPath))
        }
    }

    static func editorTarget(from entry: AppEntry) -> (targetURL: URL, appURL: URL)? {
        guard command(for: entry) == .openInEditor,
            let components = URLComponents(url: entry.url, resolvingAgainstBaseURL: false),
            let items = components.queryItems,
            let encodedPath = items.first(where: { $0.name == "path" })?.value,
            let encodedApp = items.first(where: { $0.name == "app" })?.value,
            let pathData = Data(base64Encoded: encodedPath),
            let appData = Data(base64Encoded: encodedApp),
            let path = String(bytes: pathData, encoding: .utf8), !path.isEmpty,
            let appPath = String(bytes: appData, encoding: .utf8), !appPath.isEmpty
        else { return nil }
        return (URL(fileURLWithPath: path), URL(fileURLWithPath: appPath))
    }

    private static func editorURL(path: String, appPath: String) -> URL {
        var components = URLComponents(string: "tinycast://command/open-in-editor")!
        components.queryItems = [
            URLQueryItem(name: "path", value: Data(path.utf8).base64EncodedString()),
            URLQueryItem(name: "app", value: Data(appPath.utf8).base64EncodedString()),
        ]
        return components.url!
    }

    private static func jsonFormatter(for query: String) -> AppEntry? {
        guard JSONTool.clipboardSeed(from: query) != nil else { return nil }
        // The URL carries the exact source: a generic JSON command must never discard it.
        return makeEntry(.jsonFormatter, url: jsonToolURL(text: query), subtitle: "JSON")
    }

    /// Plain typed text becomes a one-keystroke reminder; paths and JSON are already taken above.
    static func reminder(for query: String) -> AppEntry? {
        let title = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, !title.hasPrefix("/") else { return nil }
        return makeEntry(.createReminder, url: reminderURL(title: title), subtitle: title)
    }

    /// A content row that reuses the Translate quick action's id; only its carried text differs.
    static func translateRow(for query: String, allowingPath: Bool = false) -> AppEntry? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, allowingPath || !text.hasPrefix("/") else { return nil }
        return AppEntry(
            id: CommandID.translate.rawValue, name: "翻译", url: textURL(text: text),
            bundleID: nil, kind: .command, subtitle: text,
            alternateTitles: [CommandID.translate.englishName],
            iconOverride: appIcons[.translate])
    }

    /// Clipboard text opens the word picker directly; the generic command grabs a selection instead.
    static func bigBangRow(for query: String) -> AppEntry? {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !text.hasPrefix("/") else { return nil }
        return AppEntry(
            id: CommandID.bigBang.rawValue, name: "大爆炸", url: bigBangURL(text: text),
            bundleID: nil, kind: .command, subtitle: text,
            alternateTitles: [CommandID.bigBang.englishName],
            iconOverride: appIcons[.bigBang])
    }

    static func bigBangText(from entry: AppEntry) -> String? {
        guard CommandID(rawValue: entry.id) == .bigBang,
            let components = URLComponents(url: entry.url, resolvingAgainstBaseURL: false),
            let encoded = components.queryItems?.first(where: { $0.name == "text" })?.value,
            let data = Data(base64Encoded: encoded),
            let text = String(data: data, encoding: .utf8), !text.isEmpty
        else { return nil }
        return text
    }

    private static func bigBangURL(text: String) -> URL {
        var components = URLComponents(string: "tinycast://command/bigbang")!
        components.queryItems = [URLQueryItem(name: "text", value: Data(text.utf8).base64EncodedString())]
        return components.url!
    }

    static func translateText(from entry: AppEntry) -> String? {
        guard CommandID(rawValue: entry.id) == .translate,
            let components = URLComponents(url: entry.url, resolvingAgainstBaseURL: false),
            let encoded = components.queryItems?.first(where: { $0.name == "text" })?.value,
            let data = Data(base64Encoded: encoded),
            let text = String(data: data, encoding: .utf8), !text.isEmpty
        else { return nil }
        return text
    }

    private static func textURL(text: String) -> URL {
        var components = URLComponents(string: "tinycast://command/translate")!
        components.queryItems = [URLQueryItem(name: "text", value: Data(text.utf8).base64EncodedString())]
        return components.url!
    }

    static func reminderTitle(from entry: AppEntry) -> String? {
        guard CommandID(rawValue: entry.id) == .createReminder,
            let components = URLComponents(url: entry.url, resolvingAgainstBaseURL: false),
            let encoded = components.queryItems?.first(where: { $0.name == "text" })?.value,
            let data = Data(base64Encoded: encoded),
            let title = String(data: data, encoding: .utf8)
        else { return nil }
        return title
    }

    static func timerRow(for query: String, now: Date = Date()) -> AppEntry? {
        guard let draft = CountdownDraft.parse(query, now: now) else { return nil }
        let formatted = CountdownItem.formatRemaining(draft.duration)
        let title: String
        let defaultSubtitle: String
        switch draft.kind {
        case .countdown:
            title = String(localized: "Start Timer \(formatted)")
            defaultSubtitle = String(localized: "Countdown")
        case .pomodoro:
            title = String(localized: "Start Pomodoro \(formatted)")
            defaultSubtitle = String(localized: "Pomodoro")
        case .pomodoroBreak:
            title = String(localized: "Start Break \(formatted)")
            defaultSubtitle = String(localized: "Break")
        }
        return AppEntry(
            id: CommandID.startTimer.rawValue,
            name: title,
            url: timerURL(draft: draft),
            bundleID: nil,
            kind: .command,
            subtitle: draft.title ?? defaultSubtitle,
            alternateTitles: [CommandID.startTimer.englishName],
            iconOverride: appIcons[.startTimer])
    }

    static func timerDraft(from entry: AppEntry) -> CountdownDraft? {
        guard CommandID(rawValue: entry.id) == .startTimer,
            let components = URLComponents(url: entry.url, resolvingAgainstBaseURL: false),
            let items = components.queryItems,
            let rawDuration = items.first(where: { $0.name == "duration" })?.value,
            let duration = Double(rawDuration), duration >= 1,
            let rawKind = items.first(where: { $0.name == "kind" })?.value,
            let kind = CountdownDraft.Kind(rawValue: rawKind)
        else { return nil }
        let title: String?
        if let encoded = items.first(where: { $0.name == "title" })?.value,
            let data = Data(base64Encoded: encoded),
            let decoded = String(bytes: data, encoding: .utf8), !decoded.isEmpty
        {
            title = decoded
        } else {
            title = nil
        }
        return CountdownDraft(duration: duration, title: title, kind: kind)
    }

    private static func timerURL(draft: CountdownDraft) -> URL {
        var components = URLComponents(string: "tinycast://command/start-timer")!
        var items = [
            URLQueryItem(name: "duration", value: String(Int(draft.duration.rounded()))),
            URLQueryItem(name: "kind", value: draft.kind.rawValue),
        ]
        if let title = draft.title, !title.isEmpty {
            items.append(URLQueryItem(name: "title", value: Data(title.utf8).base64EncodedString()))
        }
        components.queryItems = items
        return components.url!
    }

    private static func reminderURL(title: String) -> URL {
        var components = URLComponents(string: "tinycast://command/create-reminder")!
        components.queryItems = [URLQueryItem(name: "text", value: Data(title.utf8).base64EncodedString())]
        return components.url!
    }

    static func jsonToolText(from entry: AppEntry) -> String? {
        guard CommandID(rawValue: entry.id) == .jsonFormatter,
            let components = URLComponents(url: entry.url, resolvingAgainstBaseURL: false),
            let encoded = components.queryItems?.first(where: { $0.name == "text" })?.value,
            let data = Data(base64Encoded: encoded),
            let text = String(data: data, encoding: .utf8), JSONTool.clipboardSeed(from: text) != nil
        else { return nil }
        return text
    }

    private static func jsonToolURL(text: String) -> URL {
        var components = URLComponents(string: "tinycast://command/json-formatter")!
        components.queryItems = [URLQueryItem(name: "text", value: Data(text.utf8).base64EncodedString())]
        return components.url!
    }

    /// Absolute-path text that names nothing on disk. Chip-only feedback: typed text hits this
    /// mid-keystroke (every prefix of a real path is missing), so it must never row from typing.
    static func isMissingPath(_ text: String) -> Bool {
        let path = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return path.hasPrefix("/") && path.count > 1
            && !FileManager.default.fileExists(atPath: path)
    }

    /// A command's row, built rather than looked up — `all` holds none of the query-driven ones.
    /// Commands that act through a fixed system app draw that app's real icon, not a glyph.
    private static let appIcons: [CommandID: EntryIcon] = [
        .revealInFinder: .bundle(path: "/System/Library/CoreServices/Finder.app"),
        // Stock-calendar red, so the web calendar reads as 日历 at tile size.
        .webCalendar: .tintedSymbol(name: "calendar", tint: .calendarRed),
        // The real Reminders app icon, so 添加提醒 reads as 提醒事项 at tile size.
        .createReminder: .bundle(path: "/System/Applications/Reminders.app"),
        .translate: .tintedSymbol(name: "translate", tint: .translateBlue),
        .bigBang: .tintedSymbol(name: "atom", tint: .bigBangPurple),
        .startTimer: .tintedSymbol(name: "timer", tint: .timerOrange),
        .startPomodoro: .tintedSymbol(name: "timer", tint: .timerOrange),
    ]

    nonisolated static func makeEntry(
        _ id: CommandID, url: URL? = nil, subtitle: String? = nil
    ) -> AppEntry {
        AppEntry(
            id: id.rawValue, name: id.name, url: url ?? placeholderURL(id), bundleID: nil,
            kind: id.entryKind, settingsOwner: id.owner, subtitle: subtitle,
            alternateTitles: [id.englishName],
            iconOverride: appIcons[id])
    }

    nonisolated private static func placeholderURL(_ id: CommandID) -> URL {
        URL(string: "tinycast://" + id.rawValue.replacingOccurrences(of: ":", with: "/"))!
    }
}

/// The commands a pane lists itself; its own switch, not `Enable Commands`, decides they exist.
extension SettingsTab {
    var ownedCommands: [CommandID] {
        switch self {
        case .commands: [.createCustomCommand, .searchCustomCommands]
        case .quicklinks:
            [.createQuicklink, .searchQuicklinks, .importQuicklinks, .exportQuicklinks]
        case .ai: [.quickAI, .aiChat]
        case .quickActions: [.fixGrammar, .rewrite, .translate, .summarize]
        case .fileSearch: [.searchFiles]
        case .notes: [.showNotes, .createNote, .searchNotes]
        case .snippets: [.searchSnippets, .createSnippet]
        case .navigation: [.switchWindows, .switchWindowsBackwards, .searchMenuItems]
        case .windowManagement:
            [
                .createWindowLayout, .captureWindowLayout, .switchRoom, .createRoom,
                .switchToPreviousRoom, .tidyCurrentRoom
            ]
        case .clipboard: [.clipboardHistory, .pasteSequentially]
        case .emoji: [.searchEmoji]
        case .calendar:
            [.joinNextMeeting, .mySchedule, .createEvent, .copyMeetingLink, .openInCalendar]
        default: []
        }
    }
}

extension CommandID {
    /// The pane that lists this command's controls; nil leaves it to Settings › Commands.
    var owner: SettingsTab? { Self.owners[self] }

    nonisolated private static let owners: [CommandID: SettingsTab] =
        SettingsTab.allCases.reduce(into: [:]) { table, tab in
            for command in tab.ownedCommands { table[command] = tab }
        }

    var entryKind: AppEntry.Kind {
        builtInQuickAction == nil ? .command : .quickAction
    }
}
