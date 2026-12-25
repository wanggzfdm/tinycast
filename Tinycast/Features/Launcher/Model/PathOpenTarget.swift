import Foundation

struct PathTerminal: Equatable, Hashable, Sendable {
    enum LaunchStyle: Equatable, Hashable, Sendable {
        case iTerm
        case ghostty
        case terminal
        case workspaceOpen
    }

    let id: String
    let name: String
    let appPath: String
    let launchStyle: LaunchStyle
}

struct PathEditor: Equatable, Hashable, Sendable {
    let id: String
    let name: String
    let appPath: String
    let acceptsDirectories: Bool
    let fileExtensions: Set<String>?
}

/// Pure terminal/editor selection and script generation for path content rows.
enum PathOpenTarget {
    static let terminals: [PathTerminal] = [
        PathTerminal(
            id: "ghostty", name: "Ghostty", appPath: "/Applications/Ghostty.app",
            launchStyle: .ghostty),
        PathTerminal(
            id: "iterm", name: "iTerm2", appPath: "/Applications/iTerm.app",
            launchStyle: .iTerm),
        PathTerminal(
            id: "iterm2", name: "iTerm2", appPath: "/Applications/iTerm2.app",
            launchStyle: .iTerm),
        PathTerminal(
            id: "warp", name: "Warp", appPath: "/Applications/Warp.app",
            launchStyle: .workspaceOpen),
        PathTerminal(
            id: "wezterm", name: "WezTerm", appPath: "/Applications/WezTerm.app",
            launchStyle: .workspaceOpen),
        PathTerminal(
            id: "kitty", name: "kitty", appPath: "/Applications/kitty.app",
            launchStyle: .workspaceOpen),
        PathTerminal(
            id: "terminal", name: "Terminal",
            appPath: "/System/Applications/Utilities/Terminal.app", launchStyle: .terminal),
    ]

    static let editors: [PathEditor] = [
        PathEditor(
            id: "cursor", name: "Cursor", appPath: "/Applications/Cursor.app",
            acceptsDirectories: true, fileExtensions: nil),
        PathEditor(
            id: "vscode", name: "Visual Studio Code",
            appPath: "/Applications/Visual Studio Code.app",
            acceptsDirectories: true, fileExtensions: nil),
        PathEditor(
            id: "antigravity", name: "Antigravity", appPath: "/Applications/Antigravity.app",
            acceptsDirectories: true, fileExtensions: nil),
        PathEditor(
            id: "zed", name: "Zed", appPath: "/Applications/Zed.app",
            acceptsDirectories: true, fileExtensions: nil),
        PathEditor(
            id: "windsurf", name: "Windsurf", appPath: "/Applications/Windsurf.app",
            acceptsDirectories: true, fileExtensions: nil),
        PathEditor(
            id: "trae", name: "Trae", appPath: "/Applications/Trae.app",
            acceptsDirectories: true, fileExtensions: nil),
        PathEditor(
            id: "sublime", name: "Sublime Text", appPath: "/Applications/Sublime Text.app",
            acceptsDirectories: true, fileExtensions: nil),
        PathEditor(
            id: "idea", name: "IntelliJ IDEA", appPath: "/Applications/IntelliJ IDEA.app",
            acceptsDirectories: true, fileExtensions: nil),
        PathEditor(
            id: "openidea", name: "OpenIDEA", appPath: "/Applications/OpenIDEA.app",
            acceptsDirectories: true, fileExtensions: nil),
        PathEditor(
            id: "xcode", name: "Xcode", appPath: "/Applications/Xcode.app",
            acceptsDirectories: true,
            fileExtensions: [
                "swift", "xcodeproj", "xcworkspace", "plist", "c", "h", "m", "mm",
                "cpp", "hpp", "metal", "storyboard", "xib", "strings", "xcstrings",
                "json", "yml", "yaml",
            ]),
        PathEditor(
            id: "typora", name: "Typora", appPath: "/Applications/Typora.app",
            acceptsDirectories: false,
            fileExtensions: ["md", "markdown", "mdown", "mkd", "txt"]),
    ]

    static func preferredTerminal(
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> PathTerminal? {
        terminals.first { fileExists($0.appPath) }
    }

    static func installedEditors(
        forPath path: String,
        isDirectory: Bool,
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) -> [PathEditor] {
        editors.filter { editor in
            fileExists(editor.appPath)
                && editorMatches(editor: editor, path: path, isDirectory: isDirectory)
        }
    }

    static func editorMatches(editor: PathEditor, path: String, isDirectory: Bool) -> Bool {
        if isDirectory { return editor.acceptsDirectories }
        guard let extensions = editor.fileExtensions else { return true }
        let ext = URL(fileURLWithPath: path).pathExtension.lowercased()
        return extensions.contains(ext)
    }

    static func terminalOpenScript(for terminal: PathTerminal, path: String) -> String? {
        switch terminal.launchStyle {
        case .workspaceOpen:
            return nil
        case .ghostty:
            let escapedPath = appleScriptString(path)
            return """
                tell application "Ghostty"
                    activate
                    set cfg to new surface configuration
                    set initial working directory of cfg to "\(escapedPath)"
                    if (count of windows) = 0 then
                        new window with configuration cfg
                    else
                        new tab in front window with configuration cfg
                    end if
                end tell
                """
        case .iTerm:
            let command = appleScriptString("cd " + shellQuoted(path))
            return """
                tell application "iTerm"
                    activate
                    if (count of windows) = 0 then
                        create window with default profile
                    else
                        tell current window
                            create tab with default profile
                        end tell
                    end if
                    tell current session of current window
                        write text "\(command)"
                    end tell
                end tell
                """
        case .terminal:
            let command = appleScriptString("cd " + shellQuoted(path))
            return """
                tell application "Terminal"
                    activate
                    if (count of windows) is 0 then
                        do script "\(command)"
                    else
                        do script "\(command)" in front window
                    end if
                end tell
                """
        }
    }

    private static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func appleScriptString(_ value: String) -> String {
        value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }
}
