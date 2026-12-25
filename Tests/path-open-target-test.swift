import Foundation

@MainActor
@main
struct PathOpenTargetTest {
    private static var failures = 0

    static func main() {
        testTerminalPriority()
        testTerminalScripts()
        testEditorFiltering()
        if failures > 0 {
            print("path-open-target-test: \(failures) failed")
            exit(1)
        }
        print("path-open-target-test: all passed")
    }

    private static func testTerminalPriority() {
        let allInstalled: (String) -> Bool = { _ in true }
        check(
            "Ghostty wins when all terminals exist",
            PathOpenTarget.preferredTerminal(fileExists: allInstalled)?.id == "ghostty")

        let noGhostty: (String) -> Bool = { $0 != "/Applications/Ghostty.app" }
        check(
            "iTerm2 comes after Ghostty",
            PathOpenTarget.preferredTerminal(fileExists: noGhostty)?.appPath == "/Applications/iTerm.app")

        let onlyAltITerm: (String) -> Bool = {
            $0 == "/Applications/iTerm2.app" || $0 == "/System/Applications/Utilities/Terminal.app"
        }
        check(
            "iTerm2.app fallback works",
            PathOpenTarget.preferredTerminal(fileExists: onlyAltITerm)?.id == "iterm2")

        let onlyWarpAndTerminal: (String) -> Bool = {
            $0 == "/Applications/Warp.app" || $0 == "/System/Applications/Utilities/Terminal.app"
        }
        check(
            "Warp comes before Terminal.app",
            PathOpenTarget.preferredTerminal(fileExists: onlyWarpAndTerminal)?.id == "warp")

        let onlySystemTerminal: (String) -> Bool = {
            $0 == "/System/Applications/Utilities/Terminal.app"
        }
        check(
            "Terminal.app uses /System/Applications/Utilities",
            PathOpenTarget.preferredTerminal(fileExists: onlySystemTerminal)?.appPath
                == "/System/Applications/Utilities/Terminal.app")

        check(
            "old /Applications/Utilities/Terminal.app path is ignored",
            PathOpenTarget.preferredTerminal(fileExists: { $0 == "/Applications/Utilities/Terminal.app" })
                == nil)
    }

    private static func testTerminalScripts() {
        let trickyPath = "/tmp/my \"proj\"\\dir's"
        let ghostty = PathOpenTarget.terminals.first { $0.id == "ghostty" }!
        let ghosttyScript = PathOpenTarget.terminalOpenScript(for: ghostty, path: trickyPath) ?? ""
        check(
            "Ghostty script creates surface configuration",
            ghosttyScript.contains("set cfg to new surface configuration"))
        check(
            "Ghostty script opens a window or tab",
            ghosttyScript.contains("new window with configuration cfg")
                && ghosttyScript.contains("new tab in front window with configuration cfg"))
        check(
            "Ghostty script escapes backslashes and quotes",
            ghosttyScript.contains(#"to "/tmp/my \"proj\"\\dir's""#))

        let iterm = PathOpenTarget.terminals.first { $0.id == "iterm" }!
        let itermScript = PathOpenTarget.terminalOpenScript(for: iterm, path: trickyPath) ?? ""
        check(
            "iTerm script shell-quotes and AppleScript-escapes path",
            itermScript.contains(#"write text "cd '/tmp/my \"proj\"\\dir'\\''s'""#))

        let terminal = PathOpenTarget.terminals.first { $0.id == "terminal" }!
        let terminalScript = PathOpenTarget.terminalOpenScript(for: terminal, path: "/tmp/a space") ?? ""
        check(
            "Terminal script handles spaces",
            terminalScript.contains(#"do script "cd '/tmp/a space'""#))

        for id in ["warp", "wezterm", "kitty"] {
            let term = PathOpenTarget.terminals.first { $0.id == id }!
            check(
                "\(id) delegates to workspace open",
                PathOpenTarget.terminalOpenScript(for: term, path: "/tmp") == nil)
        }
    }

    private static func testEditorFiltering() {
        let installed: Set<String> = [
            "/Applications/Cursor.app",
            "/Applications/Visual Studio Code.app",
            "/Applications/Xcode.app",
            "/Applications/Typora.app",
        ]
        let exists: (String) -> Bool = { installed.contains($0) }

        let dirIDs = PathOpenTarget.installedEditors(
            forPath: "/tmp/repo", isDirectory: true, fileExists: exists
        ).map(\.id)
        check("folder includes Cursor, VS Code, Xcode but not Typora", dirIDs == ["cursor", "vscode", "xcode"])

        let swiftIDs = PathOpenTarget.installedEditors(
            forPath: "/tmp/main.swift", isDirectory: false, fileExists: exists
        ).map(\.id)
        check("swift file includes Cursor, VS Code, Xcode", swiftIDs == ["cursor", "vscode", "xcode"])

        let mdIDs = PathOpenTarget.installedEditors(
            forPath: "/tmp/README.md", isDirectory: false, fileExists: exists
        ).map(\.id)
        check("markdown file includes Cursor, VS Code, Typora but not Xcode", mdIDs == ["cursor", "vscode", "typora"])

        let pngIDs = PathOpenTarget.installedEditors(
            forPath: "/tmp/photo.png", isDirectory: false, fileExists: exists
        ).map(\.id)
        check("image file excludes Xcode and Typora", pngIDs == ["cursor", "vscode"])
    }

    private static func check(_ name: String, _ condition: Bool) {
        if condition {
            print("ok   \(name)")
        } else {
            print("FAIL \(name)")
            failures += 1
        }
    }
}
