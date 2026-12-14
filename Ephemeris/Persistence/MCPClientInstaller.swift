import AppKit
import Foundation

/// One-click installer that adds Ephemeris to an assistant's MCP configuration.
/// Per design §5.4 + the user feedback that one-button setup is non-negotiable.
///
/// Two kinds of connection:
///
/// - **Shared local endpoint** (Claude Code, and Codex: Codex tasks in the ChatGPT
///   desktop app, the Codex CLI, and the Codex IDE extension): the client is pointed at the embedded server's
///   `http://127.0.0.1:PORT/mcp` address with the access token as a header. One
///   running server, any number of clients, no helper process.
/// - **Stdio helper** (Claude Desktop): the client launches the bundled
///   `ephemeris-mcp` binary. Claude Desktop's config file takes launch commands,
///   so it keeps this path.
///
/// **Flow per install target**:
/// 1. Show an `NSOpenPanel` pre-positioned at the config directory; the user
///    clicks "Grant Access" to authorize a sandboxed write to that folder
/// 2. Read the existing config (or start fresh), merge in the `ephemeris` entry,
///    write back atomically with a `.bak` of the previous file; existing entries
///    are preserved
/// 3. Return a result struct describing what happened
@MainActor
enum MCPClientInstaller {

    enum Target: Sendable, CaseIterable {
        case claudeCode
        case codex
        case claudeDesktop

        var displayName: String {
            switch self {
            case .claudeCode:    return "Claude Code"
            case .codex:       return "Codex"
            case .claudeDesktop: return "Claude Desktop"
            }
        }

        /// True when the client connects to the embedded server's address; false
        /// when it launches the bundled stdio helper.
        var usesSharedEndpoint: Bool {
            switch self {
            case .claudeCode, .codex: return true
            case .claudeDesktop:        return false
            }
        }

        var configDirectory: URL {
            let home = MCPClientInstaller.realHomeDirectory
            switch self {
            case .claudeCode:
                return home
            case .codex:
                return home.appendingPathComponent(".codex")
            case .claudeDesktop:
                return home.appendingPathComponent("Library/Application Support/Claude")
            }
        }

        var configFileName: String {
            switch self {
            case .claudeCode:    return ".claude.json"
            case .codex:       return "config.toml"
            case .claudeDesktop: return "claude_desktop_config.json"
            }
        }

        /// The path as the user would recognize it, for captions.
        var configDisplayPath: String {
            switch self {
            case .claudeCode:    return "~/.claude.json"
            case .codex:       return "~/.codex/config.toml"
            case .claudeDesktop: return "~/Library/Application Support/Claude/claude_desktop_config.json"
            }
        }
    }

    /// The name Ephemeris registers under in every client's config.
    nonisolated static let serverEntryKey = "ephemeris"

    /// Where the embedded server is listening, and the token it expects (nil
    /// when the user has switched the requirement off).
    nonisolated struct Endpoint: Sendable, Equatable {
        let url: URL
        let token: String?
    }

    struct InstallResult: Sendable {
        let target: Target
        let configFileURL: URL
        let wasFirstInstall: Bool   // file or entry didn't exist before
        /// What the entry points at: the server address or the helper's path.
        let connection: String
    }

    nonisolated enum InstallError: LocalizedError {
        case helperBinaryMissing
        case serverNotRunning
        case userCancelled
        case configParseFailed(underlying: String)
        case configLayoutUnsupported
        case writeFailed(underlying: String)

        var errorDescription: String? {
            switch self {
            case .helperBinaryMissing:
                return "Couldn't locate the bundled Ephemeris MCP helper. Try rebuilding the app from Xcode: the helper is built into Ephemeris.app/Contents/Helpers/ via a Run Script phase."
            case .serverNotRunning:
                return "The Ephemeris server didn't start, so there is no address to connect to. Check the status line in this window, then try again."
            case .userCancelled:
                return nil   // cancellation is silent
            case .configParseFailed(let s):
                return "Couldn't read your existing config file. It may be malformed. Details: \(s)"
            case .configLayoutUnsupported:
                return "Your config file already defines an ephemeris server in a form Ephemeris can't safely rewrite. Remove that entry and connect again, or add the server by hand with the address under Advanced."
            case .writeFailed(let s):
                return "Couldn't write the config file. Details: \(s)"
            }
        }
    }

    /// The user's real home folder. Inside the sandbox,
    /// `FileManager.homeDirectoryForCurrentUser` is the app's container, which
    /// is not where any assistant keeps its config.
    nonisolated static var realHomeDirectory: URL {
        if let entry = getpwuid(getuid()), let directory = entry.pointee.pw_dir {
            return URL(fileURLWithFileSystemRepresentation: directory, isDirectory: true, relativeTo: nil)
        }
        return FileManager.default.homeDirectoryForCurrentUser
    }

    // MARK: - Helper-binary location

    /// Returns the URL of the bundled `ephemeris-mcp` binary, or nil if it's missing.
    /// Checks production location first (inside the .app), then a dev fallback
    /// (the swift package build directory).
    static func bundledHelperBinary() -> URL? {
        // Production: Ephemeris.app/Contents/Helpers/ephemeris-mcp
        let bundleHelpers = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Helpers/ephemeris-mcp")
        if FileManager.default.fileExists(atPath: bundleHelpers.path) {
            return bundleHelpers
        }
        // Dev fallback: walk up from the executable to find tools/ephemeris-mcp/.build/release/
        // Works when running Ephemeris.app from DerivedData while the project tools/ are
        // checked out next to it.
        var search = Bundle.main.bundleURL.deletingLastPathComponent()
        for _ in 0..<8 {
            let candidate = search
                .appendingPathComponent("tools/ephemeris-mcp/.build/release/ephemeris-mcp")
            if FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            search = search.deletingLastPathComponent()
        }
        #if DEBUG
        // Last-ditch dev convenience, compiled out of release builds so a
        // mis-bundled ship build can never install a connector pointing at a
        // developer's personal checkout.
        let devHardcoded = URL(fileURLWithPath:
            "/Users/andrewburwell/Developer/MacObservatory/PHD2-Log-Viewer/tools/ephemeris-mcp/.build/release/ephemeris-mcp")
        if FileManager.default.fileExists(atPath: devHardcoded.path) {
            return devHardcoded
        }
        #endif
        return nil
    }

    // MARK: - Install entry point

    /// Run the full install for one target. Throws `InstallError.userCancelled`
    /// if the user dismisses the NSOpenPanel without picking a folder.
    ///
    /// `endpoint` is required for the shared-endpoint targets and ignored for
    /// Claude Desktop. Either way the connection is read-only: both the embedded
    /// server and the helper expose read tools only.
    static func install(_ target: Target, endpoint: Endpoint?) async throws -> InstallResult {
        let helperPath: String?
        if target.usesSharedEndpoint {
            guard endpoint != nil else { throw InstallError.serverNotRunning }
            helperPath = nil
        } else {
            guard let binaryURL = bundledHelperBinary() else { throw InstallError.helperBinaryMissing }
            helperPath = binaryURL.path
        }

        // Open NSOpenPanel pre-positioned at the config folder
        let panel = NSOpenPanel()
        panel.title = "Connect Ephemeris to \(target.displayName)"
        panel.message = "Choose the \(target.displayName) config folder to grant Ephemeris one-time access. Ephemeris adds its own entry to \(target.configFileName) and leaves everything else in the file as it is."
        panel.prompt = "Grant Access"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true   // ~/.codex and ~/.claude.json are dot-files
        panel.directoryURL = target.configDirectory

        guard panel.runModal() == .OK, let folderURL = panel.url else {
            throw InstallError.userCancelled
        }

        let accessGranted = folderURL.startAccessingSecurityScopedResource()
        defer {
            if accessGranted { folderURL.stopAccessingSecurityScopedResource() }
        }

        let configURL = folderURL.appendingPathComponent(target.configFileName)
        let fileExisted = FileManager.default.fileExists(atPath: configURL.path)
        let existing: Data?
        do {
            existing = fileExisted ? try Data(contentsOf: configURL) : nil
        } catch {
            throw InstallError.configParseFailed(underlying: "\(error)")
        }

        let output: Data
        let hadEntry: Bool
        switch target {
        case .claudeCode:
            guard let endpoint else { throw InstallError.serverNotRunning }
            (output, hadEntry) = try MCPClientConfig.mergedJSON(
                existing: existing, entry: MCPClientConfig.httpEntry(for: endpoint))
        case .claudeDesktop:
            // No env block: the helper is read-only, and re-running Connect scrubs
            // any stale EPHEMERIS_MCP_ALLOW_WRITES from older installs (the helper
            // ignores that variable now regardless).
            (output, hadEntry) = try MCPClientConfig.mergedJSON(
                existing: existing, entry: ["command": helperPath ?? ""])
        case .codex:
            guard let endpoint else { throw InstallError.serverNotRunning }
            let text: String
            if let existing {
                guard let decoded = String(data: existing, encoding: .utf8) else {
                    throw InstallError.configParseFailed(underlying: "The file is not UTF-8 text")
                }
                text = decoded
            } else {
                text = ""
            }
            let edited = try CodexConfigEditor.upsert(into: text, endpoint: endpoint)
            output = Data(edited.text.utf8)
            hadEntry = edited.replacedExisting
        }

        // Write back atomically. This file isn't ours (for Claude Code it's
        // ~/.claude.json, which holds unrelated state), so keep a .bak of the
        // previous contents: the atomic write prevents torn files, the backup
        // covers everything else.
        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            if fileExisted {
                let backupURL = configURL.appendingPathExtension("bak")
                try? FileManager.default.removeItem(at: backupURL)
                try? FileManager.default.copyItem(at: configURL, to: backupURL)
            }
            try output.write(to: configURL, options: .atomic)
        } catch {
            throw InstallError.writeFailed(underlying: "\(error)")
        }

        return InstallResult(
            target: target,
            configFileURL: configURL,
            wasFirstInstall: !fileExisted || !hadEntry,
            connection: helperPath ?? endpoint?.url.absoluteString ?? ""
        )
    }
}

// MARK: - JSON config (Claude Code, Claude Desktop)

/// The pure half of the installer: building entries and merging them into
/// existing config text. No file access, so tests can exercise it directly.
nonisolated enum MCPClientConfig {

    /// A Claude Code entry for a server reached at an address. `type` is
    /// required: Claude Code reads an entry without one as a stdio server.
    static func httpEntry(for endpoint: MCPClientInstaller.Endpoint) -> [String: Any] {
        var entry: [String: Any] = [
            "type": "http",
            "url": endpoint.url.absoluteString,
        ]
        if let token = endpoint.token {
            entry["headers"] = ["Authorization": "Bearer \(token)"]
        }
        return entry
    }

    /// Sets `mcpServers.ephemeris` in a JSON config, keeping everything else.
    /// Returns the new file contents and whether an entry was already there.
    static func mergedJSON(existing: Data?, entry: [String: Any]) throws -> (data: Data, hadEntry: Bool) {
        var root: [String: Any] = [:]
        if let existing, !existing.isEmpty {
            let parsed: Any
            do {
                parsed = try JSONSerialization.jsonObject(with: existing)
            } catch {
                throw MCPClientInstaller.InstallError.configParseFailed(underlying: "\(error)")
            }
            guard let dictionary = parsed as? [String: Any] else {
                throw MCPClientInstaller.InstallError.configParseFailed(underlying: "Root JSON value is not an object")
            }
            root = dictionary
        }
        var servers = (root["mcpServers"] as? [String: Any]) ?? [:]
        let hadEntry = servers[MCPClientInstaller.serverEntryKey] != nil
        servers[MCPClientInstaller.serverEntryKey] = entry
        root["mcpServers"] = servers
        do {
            let data = try JSONSerialization.data(
                withJSONObject: root,
                options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            )
            return (data, hadEntry)
        } catch {
            throw MCPClientInstaller.InstallError.writeFailed(underlying: "\(error)")
        }
    }

    /// The equivalent terminal command, for people who would rather not grant
    /// file access.
    static func claudeCodeCommand(for endpoint: MCPClientInstaller.Endpoint) -> String {
        var command = "claude mcp add --transport http --scope user \(MCPClientInstaller.serverEntryKey) \(endpoint.url.absoluteString)"
        if let token = endpoint.token {
            command += " --header \"Authorization: Bearer \(token)\""
        }
        return command
    }
}

// MARK: - TOML config (Codex, including Codex tasks in the ChatGPT desktop app)

/// Adds or updates the `[mcp_servers.ephemeris]` table in `~/.codex/config.toml`,
/// the file the ChatGPT desktop app, the Codex CLI, and the Codex IDE extension
/// share.
///
/// This is a line editor, not a TOML parser. It rewrites only the keys that
/// decide how the server is reached and keeps every other line in the file
/// byte for byte, including the user's per-tool approval settings under the
/// same table. Layouts it cannot edit safely are refused rather than guessed at.
nonisolated enum CodexConfigEditor {

    private static let tableName = "mcp_servers.\(MCPClientInstaller.serverEntryKey)"
    /// Keys that say how the server is reached. A table can describe an address
    /// or a launch command, never both, so a stale `command` goes too.
    private static let managedKeys: Set<String> = [
        "url", "http_headers", "bearer_token_env_var", "command", "args", "env", "env_vars", "cwd",
    ]

    static func upsert(into text: String,
                       endpoint: MCPClientInstaller.Endpoint) throws -> (text: String, replacedExisting: Bool) {
        var ours = ["url = \(quoted(endpoint.url.absoluteString))"]
        if let token = endpoint.token {
            ours.append("http_headers = { Authorization = \(quoted("Bearer \(token)")) }")
        }

        // Keep the file's own line endings: a config saved with CRLF stays CRLF.
        let lineEnding = text.contains("\r\n") ? "\r\n" : "\n"
        ours = ours.map { lineEnding == "\r\n" ? $0 + "\r" : $0 }

        var output: [String] = []
        var currentTable = ""          // "" is the root table
        var foundTable = false
        var skippingValueDepth = 0     // > 0 while inside a dropped multi-line value
        var openString: String?        // the delimiter of a multi-line string we are inside
        var droppingString = false     // that string belongs to a key being replaced

        for line in text.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)

            // Text inside a multi-line string is content, not configuration: a
            // prompt that quotes a "[mcp_servers.ephemeris]" example must not be
            // read as the table itself.
            if let delimiter = openString {
                if trimmed.components(separatedBy: delimiter).count % 2 == 0 {
                    openString = nil
                }
                if !droppingString { output.append(line) }
                if openString == nil { droppingString = false }
                continue
            }

            if skippingValueDepth > 0 {
                skippingValueDepth += bracketBalance(trimmed)
                continue
            }

            if let header = tableHeader(trimmed) {
                currentTable = header
                if header == tableName {
                    guard !foundTable else {
                        throw MCPClientInstaller.InstallError.configLayoutUnsupported
                    }
                    foundTable = true
                    output.append(line)
                    output.append(contentsOf: ours)
                    continue
                }
                if header == "\(tableName).http_headers" || header == "\(tableName).env" {
                    continue   // the table form of a key we manage; its body is dropped below
                }
                output.append(line)
                continue
            }

            if currentTable == "\(tableName).http_headers" || currentTable == "\(tableName).env" {
                continue
            }

            if let key = assignedKey(trimmed) {
                // An ephemeris server written as a dotted key or inline table
                // would collide with the table this editor writes.
                let collides = (currentTable == ""
                                && (key == "mcp_servers" || key == tableName || key.hasPrefix("\(tableName).")))
                    || (currentTable == "mcp_servers"
                        && (key == MCPClientInstaller.serverEntryKey
                            || key.hasPrefix("\(MCPClientInstaller.serverEntryKey).")))
                if collides {
                    throw MCPClientInstaller.InstallError.configLayoutUnsupported
                }
                // `http_headers.Authorization = …` is the dotted spelling of a
                // key this editor writes as an inline table; both cannot coexist.
                let managed = currentTable == tableName
                    && managedKeys.contains { key == $0 || key.hasPrefix("\($0).") }
                let value = valuePart(trimmed)
                if let delimiter = unclosedMultilineDelimiter(in: value) {
                    openString = delimiter
                    droppingString = managed
                    if !managed { output.append(line) }
                    continue
                }
                if managed {
                    skippingValueDepth = max(0, bracketBalance(value))
                    continue
                }
            }
            output.append(line)
        }
        // A file that ends inside a multi-line string or value is malformed, and
        // whatever was dropped on the way cannot be trusted.
        guard openString == nil, skippingValueDepth == 0 else {
            throw MCPClientInstaller.InstallError.configLayoutUnsupported
        }

        if !foundTable {
            while let last = output.last, last.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                output.removeLast()
            }
            let carriage = lineEnding == "\r\n" ? "\r" : ""
            if !output.isEmpty {
                // The last kept line lost its line ending to the split.
                if carriage == "\r", let last = output.last, !last.hasSuffix("\r") {
                    output[output.count - 1] = last + "\r"
                }
                output.append(carriage)
            }
            output.append("[\(tableName)]" + carriage)
            output.append(contentsOf: ours)
            output.append("")
        }
        return (output.joined(separator: "\n"), foundTable)
    }

    /// The dotted name inside a `[table]` header, with quotes and spacing
    /// removed, or nil when the line is not a table header.
    private static func tableHeader(_ trimmed: String) -> String? {
        guard trimmed.hasPrefix("[") else { return nil }
        let withoutComment = trimmed.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)[0]
            .trimmingCharacters(in: .whitespaces)
        guard withoutComment.hasSuffix("]") else { return nil }
        return withoutComment
            .trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    /// The key on a `key = value` line, with quotes and spacing removed.
    private static func assignedKey(_ trimmed: String) -> String? {
        guard !trimmed.isEmpty, !trimmed.hasPrefix("#"),
              let equals = trimmed.firstIndex(of: "=")
        else { return nil }
        return trimmed[..<equals]
            .replacingOccurrences(of: "\"", with: "")
            .replacingOccurrences(of: "'", with: "")
            .replacingOccurrences(of: " ", with: "")
    }

    /// The `"""` or `'''` that opens a multi-line string on this line and is not
    /// closed on it, or nil.
    private static func unclosedMultilineDelimiter(in value: String) -> String? {
        for delimiter in ["\"\"\"", "'''"] where value.contains(delimiter) {
            if value.components(separatedBy: delimiter).count % 2 == 0 { return delimiter }
        }
        return nil
    }

    private static func valuePart(_ trimmed: String) -> String {
        guard let equals = trimmed.firstIndex(of: "=") else { return "" }
        return String(trimmed[trimmed.index(after: equals)...])
    }

    /// Open brackets minus close brackets, ignoring anything inside quotes.
    /// Positive means an array or inline table continues on the next line.
    private static func bracketBalance(_ text: String) -> Int {
        var balance = 0
        var quote: Character?
        var escaped = false
        for character in text {
            if let open = quote {
                if escaped { escaped = false }
                else if character == "\\" && open == "\"" { escaped = true }
                else if character == open { quote = nil }
                continue
            }
            switch character {
            case "\"", "'": quote = character
            case "[", "{":  balance += 1
            case "]", "}":  balance -= 1
            case "#":       return balance
            default:        break
            }
        }
        return balance
    }

    /// A TOML basic string.
    private static func quoted(_ value: String) -> String {
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
