import Foundation
import os

/// Normalizes verbose MCP instructions, plugin descriptions, and tool schemas into concise 1-line UI summaries.
public enum MCPDescriptionFormatter {
    private static let boilerplatePrefixes: [String] = [
        "when:",
        "when not:",
        "returns:",
        "example:",
        "examples:",
        "capabilities:",
        "important:",
        "usage:",
        "parameters:",
        "note:",
        "notes:",
        "recovery:",
        "tip:",
        "tips:"
    ]

    private static let abbreviationSuffixes: [String] = [
        "e.g.",
        "i.e.",
        "vs.",
        "etc.",
        "approx.",
        "fig.",
        "no.",
        "inc.",
        "ltd.",
        "corp.",
        "jr.",
        "sr.",
        "st.",
        "dr.",
        "mr.",
        "mrs.",
        "ms.",
        "u.s.",
        "u.k.",
        "z.ai."
    ]

    public static func summarize(_ raw: String?, maxLength: Int = 140) -> String? {
        guard let raw else { return nil }
        let trimmedRaw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRaw.isEmpty, maxLength >= 4 else {
            return nil
        }

        let lines = trimmedRaw.components(separatedBy: .newlines)
        let paragraphs = extractParagraphs(from: lines)
        guard !paragraphs.isEmpty else { return nil }

        let chosenParagraph: String
        if paragraphs.count > 1,
           paragraphs[0].isHeadingOnly,
           paragraphs[0].text.count <= 48,
           !containsSentencePunctuation(paragraphs[0].text) {
            chosenParagraph = paragraphs[1].text
        } else {
            chosenParagraph = paragraphs[0].text
        }

        let cleaned = cleanInlineMarkdown(chosenParagraph)
        guard !cleaned.isEmpty else { return nil }

        let firstSentence = extractFirstSentence(from: cleaned)
        return truncateToWordBoundary(firstSentence, maxLength: maxLength)
    }

    private struct ExtractedParagraph {
        let text: String
        let isHeadingOnly: Bool
    }

    private static func extractParagraphs(from lines: [String]) -> [ExtractedParagraph] {
        var paragraphs: [ExtractedParagraph] = []
        var currentLines: [String] = []
        var currentIsHeadingOnly = false
        var inFencedCodeBlock = false

        func flushCurrent() {
            guard !currentLines.isEmpty else { return }
            let joined = currentLines.joined(separator: " ")
            if !joined.isEmpty {
                paragraphs.append(ExtractedParagraph(text: joined, isHeadingOnly: currentIsHeadingOnly))
            }
            currentLines.removeAll(keepingCapacity: true)
            currentIsHeadingOnly = false
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)

            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                inFencedCodeBlock.toggle()
                if !currentLines.isEmpty {
                    flushCurrent()
                    if paragraphs.count >= 2 || !(paragraphs.first?.isHeadingOnly ?? false) {
                        break
                    }
                }
                continue
            }

            if inFencedCodeBlock {
                continue
            }

            if trimmed.isEmpty {
                if !currentLines.isEmpty {
                    flushCurrent()
                    if paragraphs.count >= 2 || !(paragraphs.first?.isHeadingOnly ?? false) {
                        break
                    }
                }
                continue
            }

            let lower = trimmed.lowercased()
            if boilerplatePrefixes.contains(where: { lower.hasPrefix($0) }) {
                if !currentLines.isEmpty {
                    flushCurrent()
                }
                break
            }

            let wasHeading = trimmed.hasPrefix("#")
            let stripped = stripLeadingMarkdownSyntax(trimmed)
            guard !stripped.isEmpty else { continue }

            if currentLines.isEmpty {
                currentIsHeadingOnly = wasHeading
            } else {
                currentIsHeadingOnly = false
            }
            currentLines.append(stripped)
        }

        if !currentLines.isEmpty {
            flushCurrent()
        }

        return paragraphs
    }

    private static func stripLeadingMarkdownSyntax(_ line: String) -> String {
        var text = line
        if text.hasPrefix("#") {
            text = String(text.drop(while: { $0 == "#" })).trimmingCharacters(in: .whitespaces)
        }
        for bullet in ["- ", "* ", "+ ", "• "] {
            if text.hasPrefix(bullet) {
                text = String(text.dropFirst(bullet.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        if text.hasPrefix(">") {
            text = String(text.dropFirst()).trimmingCharacters(in: .whitespaces)
        }
        return text
    }

    private static func cleanInlineMarkdown(_ text: String) -> String {
        var result = text
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "__", with: "")
            .replacingOccurrences(of: "`", with: "")

        result = stripMarkdownLinks(in: result)
        return result
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private static func stripMarkdownLinks(in text: String) -> String {
        guard text.contains("[") && text.contains("](") else { return text }
        var output = ""
        output.reserveCapacity(text.count)
        var index = text.startIndex

        while index < text.endIndex {
            if text[index] == "[",
               let closeBracket = text[text.index(after: index)...].firstIndex(of: "]"),
               text.index(after: closeBracket) < text.endIndex,
               text[text.index(after: closeBracket)] == "(",
               let closeParen = text[text.index(after: text.index(after: closeBracket))...].firstIndex(of: ")") {
                output.append(contentsOf: text[text.index(after: index)..<closeBracket])
                index = text.index(after: closeParen)
                continue
            }
            output.append(text[index])
            index = text.index(after: index)
        }
        return output
    }

    private static func containsSentencePunctuation(_ text: String) -> Bool {
        text.contains(".") || text.contains("!") || text.contains("?") || text.contains(":")
    }

    private static func extractFirstSentence(from text: String) -> String {
        var charOffset = 0
        var idx = text.startIndex

        while idx < text.endIndex {
            let ch = text[idx]
            let nextIdx = text.index(after: idx)
            let isFollowedByWhitespaceOrEnd = (nextIdx == text.endIndex) || text[nextIdx].isWhitespace

            if (ch == "." || ch == "!" || ch == "?"),
               charOffset >= 20,
               isFollowedByWhitespaceOrEnd {
                if ch == "." && isNonSentencePeriod(in: text, dotIndex: idx) {
                    idx = nextIdx
                    charOffset += 1
                    continue
                }
                return String(text[...idx])
            }

            idx = nextIdx
            charOffset += 1
        }

        return text
    }

    private static func isNonSentencePeriod(in text: String, dotIndex: String.Index) -> Bool {
        let nextIdx = text.index(after: dotIndex)
        if nextIdx < text.endIndex && text[nextIdx].isNumber {
            return true
        }

        let prefixIncludingDot = String(text[...dotIndex]).lowercased()
        if abbreviationSuffixes.contains(where: { prefixIncludingDot.hasSuffix($0) }) {
            return true
        }

        if dotIndex > text.startIndex {
            let prevIdx = text.index(before: dotIndex)
            let prevChar = text[prevIdx]
            if prevChar.isLetter, prevIdx > text.startIndex {
                let beforePrevIdx = text.index(before: prevIdx)
                if text[beforePrevIdx] == "." {
                    return true
                }
            }
        }

        return false
    }

    private static func truncateToWordBoundary(_ text: String, maxLength: Int) -> String {
        guard text.count > maxLength else { return text }
        let limit = max(1, maxLength - 1)
        let prefixEnd = text.index(text.startIndex, offsetBy: limit, limitedBy: text.endIndex) ?? text.endIndex
        let rawPrefix = String(text[..<prefixEnd])

        let truncated: String
        if let lastSpace = rawPrefix.lastIndex(of: " "),
           rawPrefix.distance(from: rawPrefix.startIndex, to: lastSpace) >= max(4, limit / 3) {
            truncated = String(rawPrefix[..<lastSpace])
        } else {
            truncated = rawPrefix
        }

        let cleanedEnd = truncated.trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ",;:-–—")))
        return (cleanedEnd.isEmpty ? truncated : cleanedEnd) + "…"
    }
}

/// Read-only, zero-subprocess resolver providing 4-layer metadata descriptions for MCP servers, MCP tools, and built-in tools.
public final class LocalMCPMetadataResolver: Sendable {
    public struct Snapshot: Sendable {
        private let resolver: LocalMCPMetadataResolver
        private let instructionsByServer: [String: String]
        private let pluginByServer: [String: String]
        private let packageByServer: [String: String]
        private let mcpDirsByServer: [String: [URL]]
        private let serverAliases: [String: String]
        private let catalog: ParametricCatalog

        fileprivate init(
            resolver: LocalMCPMetadataResolver,
            instructionsByServer: [String: String],
            pluginByServer: [String: String],
            packageByServer: [String: String],
            mcpDirsByServer: [String: [URL]],
            serverAliases: [String: String],
            catalog: ParametricCatalog
        ) {
            self.resolver = resolver
            self.instructionsByServer = instructionsByServer
            self.pluginByServer = pluginByServer
            self.packageByServer = packageByServer
            self.mcpDirsByServer = mcpDirsByServer
            self.serverAliases = serverAliases
            self.catalog = catalog
        }

        public func serverSummary(for serverName: String) -> String? {
            let keys = lookupKeys(for: serverName)
            guard !keys.isEmpty else { return nil }

            // Layer 1: Antigravity MCP instructions.md
            for key in keys {
                if let summary = instructionsByServer[key] {
                    return summary
                }
            }

            // Layer 2: Local plugin manifests (plugin.json)
            for key in keys {
                if let summary = pluginByServer[key] {
                    return summary
                }
            }

            // Layer 3: Local package.json resolved from configured command/args
            for key in keys {
                if let summary = packageByServer[key] {
                    return summary
                }
            }

            // Layer 4: Bundled / OTA ParametricCatalog fallback
            for key in keys {
                if let raw = catalog.mcpServerDescription(for: key),
                   let summary = MCPDescriptionFormatter.summarize(raw) {
                    return summary
                }
            }

            return nil
        }

        public func mcpToolSummary(serverName: String, toolName: String) -> String? {
            let trimmedTool = toolName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedTool.isEmpty else { return nil }

            if LocalMCPMetadataResolver.isSafeToolFilename(trimmedTool) {
                let candidateDirs = resolveMCPDirectories(for: serverName)
                for dirURL in candidateDirs {
                    let schemaURL = dirURL.appendingPathComponent("\(trimmedTool).json", isDirectory: false)
                    if let summary = resolver.readToolSchemaSummaryCached(at: schemaURL) {
                        return summary
                    }
                }
            }

            switch trimmedTool.lowercased() {
            case "list_resources":
                return "List available resources exposed by this MCP server"
            case "read_resource":
                return "Read contents of a specific resource from this MCP server"
            default:
                return nil
            }
        }

        public func builtInToolSummary(for toolName: String) -> String? {
            let lower = toolName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !lower.isEmpty else { return nil }

            if let catalogDesc = catalog.builtInToolDescription(for: lower),
               let summary = MCPDescriptionFormatter.summarize(catalogDesc) {
                return summary
            }

            if let fallbackDesc = LocalMCPMetadataResolver.emergencyBuiltInFallbacks[lower] {
                return fallbackDesc
            }
            return nil
        }

        private func lookupKeys(for serverName: String) -> [String] {
            let trimmed = serverName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmed.isEmpty else { return [] }

            var ordered: [String] = []
            var seen: Set<String> = []

            func appendUnique(_ candidate: String) {
                guard !candidate.isEmpty, seen.insert(candidate).inserted else { return }
                ordered.append(candidate)
            }

            appendUnique(trimmed)
            if let aliasTarget = serverAliases[trimmed] {
                appendUnique(aliasTarget)
            }

            let hyphenated = trimmed.replacingOccurrences(of: "_", with: "-")
            appendUnique(hyphenated)
            if let aliasTarget = serverAliases[hyphenated] {
                appendUnique(aliasTarget)
            }

            let underscored = trimmed.replacingOccurrences(of: "-", with: "_")
            appendUnique(underscored)
            if let aliasTarget = serverAliases[underscored] {
                appendUnique(aliasTarget)
            }

            return ordered
        }

        private func resolveMCPDirectories(for serverName: String) -> [URL] {
            var dirs: [URL] = []
            var seenPaths: Set<String> = []

            for key in lookupKeys(for: serverName) {
                if let matched = mcpDirsByServer[key] {
                    for url in matched where seenPaths.insert(url.path).inserted {
                        dirs.append(url)
                    }
                }
            }
            return dirs
        }
    }

    private struct CachedTextEntry: Sendable {
        let fileSize: UInt64
        let modifiedAt: Date
        let extractedText: String?
    }

    private struct FileCacheState: Sendable {
        var entries: [String: CachedTextEntry] = [:]
        var insertionOrder: [String] = []
    }

    private static let maxCachedFileEntries = 512
    private static let maxSmallMetadataBytes = 64 * 1024
    private static let maxToolSchemaBytes = 128 * 1024
    private static let maxInstalledPluginsBytes = 512 * 1024

    private static let runtimeExecutableNames: Set<String> = [
        "node", "npx", "bun", "bunx", "deno",
        "python", "python3", "uv", "uvx",
        "ruby", "perl", "sh", "bash", "zsh",
        "xcrun", "agy-node"
    ]

    private static let stopParentDirectoryNames: Set<String> = [
        "node_modules", "usr", "opt", "Library"
    ]

    private static let skipPackageReadDirectoryNames: Set<String> = [
        ".bin", "bin", "sbin"
    ]

    private static let emergencyBuiltInFallbacks: [String: String] = [
        "bash": "Run shell commands in the workspace terminal",
        "run_command": "Execute a shell command in the workspace",
        "exec_command": "Start a shell command or interactive PTY session",
        "read": "Read file contents by line range",
        "read_file": "Read contents of a local text or media file",
        "edit": "Make targeted text replacements in a file",
        "edit_file": "Apply targeted string replacements to an existing file",
        "write": "Create or overwrite a file with new contents",
        "write_file": "Create, overwrite, or append content to a file",
        "apply_patch": "Apply structured unified patches to create or edit files",
        "grep": "Search file contents with regular expressions",
        "glob": "Find files matching glob path patterns",
        "web_search": "Search the web for up-to-date answers",
        "search_web": "Search the web and return summarized results with citations",
        "agent": "Delegate a specialized task to a subagent",
        "invoke_subagent": "Launch a background subagent for delegated work"
    ]

    private struct ToolSchemaDTO: Decodable {
        let description: String?
    }

    private struct AntigravityPluginManifestDTO: Decodable {
        let name: String?
        let description: String?
    }

    private struct CodexPluginManifestDTO: Decodable {
        struct InterfaceDTO: Decodable {
            let shortDescription: String?
            let longDescription: String?
        }
        let name: String?
        let description: String?
        let interface: InterfaceDTO?
    }

    private struct ClaudeInstalledPluginsDTO: Decodable {
        struct InstallRecordDTO: Decodable {
            let installPath: String?
        }
        let plugins: [String: [InstallRecordDTO]]?
    }

    private struct ClaudePluginManifestDTO: Decodable {
        let name: String?
        let description: String?
    }

    private let antigravityMCPDirectory: URL
    private let antigravityPluginsDirectory: URL
    private let codexPluginsCacheDirectory: URL
    private let claudeInstalledPluginsURL: URL
    private let homeDirectory: URL
    private let folderAccess: FolderAccessStore
    private let catalogProvider: @Sendable () -> ParametricCatalog
    private let fileCacheLock = OSAllocatedUnfairLock<FileCacheState>(initialState: FileCacheState())

    public init(
        antigravityMCPDirectory: URL? = nil,
        antigravityPluginsDirectory: URL? = nil,
        codexPluginsCacheDirectory: URL? = nil,
        claudeInstalledPluginsURL: URL? = nil,
        homeDirectory: URL? = nil,
        folderAccess: FolderAccessStore = .shared,
        catalogProvider: (@Sendable () -> ParametricCatalog)? = nil
    ) {
        self.folderAccess = folderAccess
        let resolvedHome = homeDirectory ?? FileManager.default.homeDirectoryForCurrentUser
        self.homeDirectory = resolvedHome
        self.antigravityMCPDirectory = antigravityMCPDirectory
            ?? resolvedHome.appendingPathComponent(".gemini/antigravity/mcp", isDirectory: true)
        self.antigravityPluginsDirectory = antigravityPluginsDirectory
            ?? resolvedHome.appendingPathComponent(".gemini/config/plugins", isDirectory: true)
        self.codexPluginsCacheDirectory = codexPluginsCacheDirectory
            ?? resolvedHome.appendingPathComponent(".codex/plugins/cache", isDirectory: true)
        self.claudeInstalledPluginsURL = claudeInstalledPluginsURL
            ?? resolvedHome.appendingPathComponent(".claude/plugins/installed_plugins.json", isDirectory: false)
        self.catalogProvider = catalogProvider ?? { ParametricCatalogStore.shared.activeCatalog }
    }

    public func fingerprintPaths() -> [URL] {
        var paths: [URL] = [
            antigravityMCPDirectory,
            antigravityPluginsDirectory,
            codexPluginsCacheDirectory,
            claudeInstalledPluginsURL
        ]

        let fm = FileManager.default
        if let mcpDirs = try? fm.contentsOfDirectory(
            at: antigravityMCPDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for dirURL in mcpDirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                paths.append(dirURL)
                paths.append(dirURL.appendingPathComponent("instructions.md", isDirectory: false))
            }
        }

        if let pluginDirs = try? fm.contentsOfDirectory(
            at: antigravityPluginsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for dirURL in pluginDirs.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                paths.append(dirURL.appendingPathComponent("plugin.json", isDirectory: false))
                paths.append(dirURL.appendingPathComponent("mcp_config.json", isDirectory: false))
            }
        }

        return paths
    }

    public func catalogVersion() -> String {
        catalogProvider().catalogVersion
    }

    public func prepareSnapshot(configuredCommandPathsByServer: [String: [String]] = [:]) -> Snapshot {
        var instructionsByServer: [String: String] = [:]
        var pluginByServer: [String: String] = [:]
        var packageByServer: [String: String] = [:]
        var mcpDirsByServer: [String: [URL]] = [:]
        var serverAliases: [String: String] = [:]

        // Layer 2a: Antigravity plugins (~/.gemini/config/plugins/*)
        loadAntigravityPlugins(
            into: &pluginByServer,
            aliases: &serverAliases
        )

        // Layer 2b: Codex plugins cache (~/.codex/plugins/cache/*/*/*/.codex-plugin/plugin.json)
        loadCodexPlugins(into: &pluginByServer)

        // Layer 2c: Claude installed plugins (~/.claude/plugins/installed_plugins.json)
        loadClaudePlugins(into: &pluginByServer, aliases: &serverAliases)

        // Layer 1 + tool schema directories: Antigravity MCP folder (~/.gemini/antigravity/mcp/*)
        scanAntigravityMCPDirectories(
            instructionsByServer: &instructionsByServer,
            mcpDirsByServer: &mcpDirsByServer,
            aliases: serverAliases
        )

        // Layer 3: Local package.json resolution from configured command/args across all providers
        resolveLocalPackageDescriptions(
            configuredCommandPathsByServer: configuredCommandPathsByServer,
            into: &packageByServer
        )

        return Snapshot(
            resolver: self,
            instructionsByServer: instructionsByServer,
            pluginByServer: pluginByServer,
            packageByServer: packageByServer,
            mcpDirsByServer: mcpDirsByServer,
            serverAliases: serverAliases,
            catalog: catalogProvider()
        )
    }

    public static func isSafeToolFilename(_ toolName: String) -> Bool {
        guard !toolName.isEmpty,
              toolName.count <= 128,
              !toolName.hasPrefix("."),
              !toolName.contains(".."),
              !toolName.contains("/"),
              !toolName.contains("\\"),
              !toolName.contains("\0") else {
            return false
        }

        return toolName.unicodeScalars.allSatisfy { scalar in
            let v = scalar.value
            return (v >= 0x30 && v <= 0x39) // 0-9
                || (v >= 0x41 && v <= 0x5A) // A-Z
                || (v >= 0x61 && v <= 0x7A) // a-z
                || v == 0x2E // .
                || v == 0x5F // _
                || v == 0x2D // -
        }
    }

    /// Extracts ordered candidate executable/script paths (`args` first, then `command`) per MCP server key from JSON configs.
    public static func parseJSONServerCommandArgs(
        data: Data?,
        includeNestedProjects: Bool
    ) -> [String: [String]] {
        guard let data,
              !data.isEmpty,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }

        var result: [String: [String]] = [:]

        func extract(from container: [String: Any]) {
            guard let servers = container["mcpServers"] as? [String: Any] else { return }
            for (serverName, rawEntry) in servers where !serverName.isEmpty {
                guard let dict = rawEntry as? [String: Any] else { continue }
                var paths: [String] = []
                if let args = dict["args"] as? [Any] {
                    for arg in args {
                        if let str = (arg as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                           !str.isEmpty {
                            paths.append(str)
                        }
                    }
                }
                if let command = (dict["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !command.isEmpty {
                    paths.append(command)
                }
                if !paths.isEmpty {
                    result[serverName, default: []].append(contentsOf: paths)
                }
            }
        }

        extract(from: root)

        if includeNestedProjects,
           let projects = root["projects"] as? [String: Any] {
            for projectObj in projects.values {
                if let projectDict = projectObj as? [String: Any] {
                    extract(from: projectDict)
                }
            }
        }

        return result
    }

    /// Extracts ordered candidate executable/script paths (`args` first, then `command`) per `[mcp_servers.<name>]` table from Codex TOML.
    public static func parseCodexTOMLServerCommandArgs(fromTOML content: String) -> [String: [String]] {
        let prefix = "[mcp_servers."
        var commandByServer: [String: String] = [:]
        var argsByServer: [String: [String]] = [:]
        var orderedServers: [String] = []
        var seenServers: Set<String> = []

        var currentServer: String?
        var collectingArgsBuffer: String?

        func ensureServer(_ name: String) {
            if seenServers.insert(name).inserted {
                orderedServers.append(name)
            }
        }

        func finishCollectingArgs(lineFragment: String, for server: String) {
            let buffer = (collectingArgsBuffer ?? "") + " " + lineFragment
            if let closeIdx = firstUnquotedClosingBracketIndex(in: buffer) {
                let inside = String(buffer[..<closeIdx])
                let parsed = parseTOMLQuotedStrings(in: inside)
                if !parsed.isEmpty {
                    argsByServer[server, default: []].append(contentsOf: parsed)
                }
                collectingArgsBuffer = nil
            } else {
                collectingArgsBuffer = buffer
            }
        }

        for rawLine in content.split(whereSeparator: \.isNewline) {
            let strippedLine = MCPUsageParser.stripTOMLComment(from: String(rawLine))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !strippedLine.isEmpty else { continue }

            if strippedLine.hasPrefix("[") && strippedLine.hasSuffix("]") && collectingArgsBuffer == nil {
                if strippedLine.hasPrefix(prefix) {
                    let innerStart = strippedLine.index(strippedLine.startIndex, offsetBy: prefix.count)
                    let innerEnd = strippedLine.index(before: strippedLine.endIndex)
                    guard innerStart < innerEnd else {
                        currentServer = nil
                        continue
                    }
                    let inside = String(strippedLine[innerStart..<innerEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if MCPUsageParser.firstUnquotedDotIndex(in: inside) != nil {
                        currentServer = nil
                    } else {
                        let cleanedName = MCPUsageParser.stripSurroundingQuotes(inside)
                        if !cleanedName.isEmpty {
                            currentServer = cleanedName
                            ensureServer(cleanedName)
                        } else {
                            currentServer = nil
                        }
                    }
                } else {
                    currentServer = nil
                }
                continue
            }

            guard let server = currentServer else { continue }

            if collectingArgsBuffer != nil {
                finishCollectingArgs(lineFragment: strippedLine, for: server)
                continue
            }

            guard let eqIdx = strippedLine.firstIndex(of: "=") else { continue }
            let key = String(strippedLine[..<eqIdx]).trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let value = String(strippedLine[strippedLine.index(after: eqIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)

            if key == "command" {
                let parsedCommand = MCPUsageParser.stripSurroundingQuotes(value)
                if !parsedCommand.isEmpty {
                    commandByServer[server] = parsedCommand
                }
            } else if key == "args", value.hasPrefix("[") {
                let afterOpen = String(value.dropFirst())
                collectingArgsBuffer = ""
                finishCollectingArgs(lineFragment: afterOpen, for: server)
            }
        }

        var result: [String: [String]] = [:]
        for server in orderedServers {
            var paths = argsByServer[server] ?? []
            if let command = commandByServer[server], !command.isEmpty {
                paths.append(command)
            }
            if !paths.isEmpty {
                result[server] = paths
            }
        }
        return result
    }

    // MARK: - Private Layer Loaders

    private func loadAntigravityPlugins(
        into pluginByServer: inout [String: String],
        aliases: inout [String: String]
    ) {
        let fm = FileManager.default
        guard let pluginDirs = try? fm.contentsOfDirectory(
            at: antigravityPluginsDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for pluginDir in pluginDirs {
            let pluginJSONURL = pluginDir.appendingPathComponent("plugin.json", isDirectory: false)
            let mcpConfigURL = pluginDir.appendingPathComponent("mcp_config.json", isDirectory: false)

            guard let pluginData = readBoundedData(from: pluginJSONURL, maxBytes: Self.maxSmallMetadataBytes),
                  let manifest = try? JSONDecoder().decode(AntigravityPluginManifestDTO.self, from: pluginData),
                  let summary = MCPDescriptionFormatter.summarize(manifest.description) else {
                continue
            }

            let pluginName = manifest.name?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty
                ?? pluginDir.lastPathComponent
            let pluginKey = pluginName.lowercased()
            if pluginByServer[pluginKey] == nil {
                pluginByServer[pluginKey] = summary
            }

            if let mcpData = readBoundedData(from: mcpConfigURL, maxBytes: Self.maxSmallMetadataBytes),
               let root = try? JSONSerialization.jsonObject(with: mcpData) as? [String: Any],
               let servers = root["mcpServers"] as? [String: Any] {
                for serverKey in servers.keys where !serverKey.isEmpty {
                    let lowerServer = serverKey.lowercased()
                    let prefixedKey = "\(pluginKey)_\(lowerServer)"
                    if pluginByServer[prefixedKey] == nil {
                        pluginByServer[prefixedKey] = summary
                    }
                    if pluginByServer[lowerServer] == nil {
                        pluginByServer[lowerServer] = summary
                    }
                    aliases[prefixedKey] = lowerServer
                    if aliases[lowerServer] == nil {
                        aliases[lowerServer] = prefixedKey
                    }
                }
            }
        }
    }

    private func loadCodexPlugins(into pluginByServer: inout [String: String]) {
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: codexPluginsCacheDirectory,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsPackageDescendants]
        ) else {
            return
        }

        let baseDepth = codexPluginsCacheDirectory.pathComponents.count
        while let fileURL = enumerator.nextObject() as? URL {
            let depth = fileURL.pathComponents.count - baseDepth
            if depth > 5 {
                enumerator.skipDescendants()
                continue
            }

            guard fileURL.lastPathComponent == "plugin.json",
                  fileURL.deletingLastPathComponent().lastPathComponent == ".codex-plugin" else {
                continue
            }

            guard let data = readBoundedData(from: fileURL, maxBytes: Self.maxSmallMetadataBytes),
                  let manifest = try? JSONDecoder().decode(CodexPluginManifestDTO.self, from: data) else {
                continue
            }

            let rawDesc = manifest.interface?.shortDescription?.nilIfEmpty
                ?? manifest.interface?.longDescription?.nilIfEmpty
                ?? manifest.description?.nilIfEmpty
            guard let summary = MCPDescriptionFormatter.summarize(rawDesc) else { continue }

            if let pluginName = manifest.name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !pluginName.isEmpty,
               pluginByServer[pluginName] == nil {
                pluginByServer[pluginName] = summary
            }
        }
    }

    private func loadClaudePlugins(
        into pluginByServer: inout [String: String],
        aliases: inout [String: String]
    ) {
        guard let data = readBoundedData(from: claudeInstalledPluginsURL, maxBytes: Self.maxInstalledPluginsBytes),
              let dto = try? JSONDecoder().decode(ClaudeInstalledPluginsDTO.self, from: data),
              let plugins = dto.plugins else {
            return
        }

        for records in plugins.values {
            for record in records {
                guard let rawPath = record.installPath?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !rawPath.isEmpty else {
                    continue
                }
                let installURL = URL(fileURLWithPath: rawPath, isDirectory: true)
                let primaryPluginJSON = installURL
                    .appendingPathComponent(".claude-plugin", isDirectory: true)
                    .appendingPathComponent("plugin.json", isDirectory: false)
                let fallbackPluginJSON = installURL.appendingPathComponent("plugin.json", isDirectory: false)

                let pluginData = readBoundedData(from: primaryPluginJSON, maxBytes: Self.maxSmallMetadataBytes)
                    ?? readBoundedData(from: fallbackPluginJSON, maxBytes: Self.maxSmallMetadataBytes)
                guard let pluginData,
                      let manifest = try? JSONDecoder().decode(ClaudePluginManifestDTO.self, from: pluginData),
                      let summary = MCPDescriptionFormatter.summarize(manifest.description) else {
                    continue
                }

                if let name = manifest.name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                   !name.isEmpty,
                   pluginByServer[name] == nil {
                    pluginByServer[name] = summary
                }

                let mcpJSON = installURL.appendingPathComponent(".mcp.json", isDirectory: false)
                if let mcpData = readBoundedData(from: mcpJSON, maxBytes: Self.maxSmallMetadataBytes),
                   let root = try? JSONSerialization.jsonObject(with: mcpData) as? [String: Any] {
                    let servers = (root["mcpServers"] as? [String: Any]) ?? root
                    for serverKey in servers.keys where !serverKey.isEmpty && serverKey != "mcpServers" {
                        let lowerServer = serverKey.lowercased()
                        if pluginByServer[lowerServer] == nil {
                            pluginByServer[lowerServer] = summary
                        }
                        if let pluginName = manifest.name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                           !pluginName.isEmpty {
                            let prefixed = "\(pluginName)_\(lowerServer)"
                            aliases[prefixed] = lowerServer
                            if aliases[lowerServer] == nil {
                                aliases[lowerServer] = prefixed
                            }
                        }
                    }
                }
            }
        }
    }

    private func scanAntigravityMCPDirectories(
        instructionsByServer: inout [String: String],
        mcpDirsByServer: inout [String: [URL]],
        aliases: [String: String]
    ) {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: antigravityMCPDirectory,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return
        }

        for dirURL in entries {
            guard let values = try? dirURL.resourceValues(forKeys: [.isDirectoryKey]),
                  values.isDirectory == true else {
                continue
            }

            let dirKey = dirURL.lastPathComponent.lowercased()
            mcpDirsByServer[dirKey, default: []].append(dirURL)

            if let bareAlias = aliases[dirKey], bareAlias != dirKey {
                mcpDirsByServer[bareAlias, default: []].append(dirURL)
            }

            let instructionsURL = dirURL.appendingPathComponent("instructions.md", isDirectory: false)
            if let summary = readInstructionsSummaryCached(at: instructionsURL) {
                if instructionsByServer[dirKey] == nil {
                    instructionsByServer[dirKey] = summary
                }
                if let bareAlias = aliases[dirKey], instructionsByServer[bareAlias] == nil {
                    instructionsByServer[bareAlias] = summary
                }
            }
        }
    }

    private func resolveLocalPackageDescriptions(
        configuredCommandPathsByServer: [String: [String]],
        into packageByServer: inout [String: String]
    ) {
        for (serverName, candidatePaths) in configuredCommandPathsByServer {
            let key = serverName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !key.isEmpty, packageByServer[key] == nil else { continue }

            for candidate in candidatePaths {
                guard let summary = resolvePackageDescription(forCandidatePath: candidate) else { continue }
                packageByServer[key] = summary
                break
            }
        }
    }

    private func resolvePackageDescription(forCandidatePath rawCandidate: String) -> String? {
        let trimmed = rawCandidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let expandedPath: String
        if trimmed.hasPrefix("~/") {
            expandedPath = homeDirectory.appendingPathComponent(String(trimmed.dropFirst(2))).path
        } else if trimmed.hasPrefix("/") {
            expandedPath = trimmed
        } else {
            return nil
        }

        let rawURL = URL(fileURLWithPath: expandedPath)
        let lastComponent = rawURL.lastPathComponent.lowercased()
        if Self.runtimeExecutableNames.contains(lastComponent) {
            return nil
        }

        let fm = FileManager.default
        guard folderAccess.allowsReading(rawURL.path), fm.fileExists(atPath: rawURL.path) else {
            return nil
        }

        let resolvedURL = rawURL.resolvingSymlinksInPath()
        let startDirectory = fm.fileExists(atPath: resolvedURL.path)
            ? resolvedURL.deletingLastPathComponent()
            : rawURL.deletingLastPathComponent()

        let normalizedHome = homeDirectory.standardizedFileURL.path
        var currentDir = startDirectory.standardizedFileURL

        for _ in 0..<4 {
            let currentPath = currentDir.path
            let dirName = currentDir.lastPathComponent
            if currentPath == "/" || currentPath == normalizedHome || Self.stopParentDirectoryNames.contains(dirName) {
                break
            }

            if !Self.skipPackageReadDirectoryNames.contains(dirName) {
                let packageJSONURL = currentDir.appendingPathComponent("package.json", isDirectory: false)
                if let summary = readPackageDescriptionCached(at: packageJSONURL) {
                    return summary
                }
            }

            let parent = currentDir.deletingLastPathComponent().standardizedFileURL
            if parent.path == currentPath {
                break
            }
            currentDir = parent
        }

        return nil
    }

    // MARK: - Cached File Readers

    private func readInstructionsSummaryCached(at url: URL) -> String? {
        readCachedText(at: url, maxBytes: Self.maxSmallMetadataBytes) { data in
            guard let content = String(data: data, encoding: .utf8) else { return nil }
            return MCPDescriptionFormatter.summarize(content)
        }
    }

    private func readPackageDescriptionCached(at url: URL) -> String? {
        readCachedText(at: url, maxBytes: Self.maxSmallMetadataBytes) { data in
            guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let rawDesc = obj["description"] as? String else {
                return nil
            }
            return MCPDescriptionFormatter.summarize(rawDesc)
        }
    }

    private func readToolSchemaSummaryCached(at url: URL) -> String? {
        readCachedText(at: url, maxBytes: Self.maxToolSchemaBytes) { data in
            guard let dto = try? JSONDecoder().decode(ToolSchemaDTO.self, from: data) else {
                return nil
            }
            return MCPDescriptionFormatter.summarize(dto.description)
        }
    }

    private func readCachedText(
        at url: URL,
        maxBytes: Int,
        extractor: (Data) -> String?
    ) -> String? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]),
              values.isRegularFile == true,
              let fileSize = values.fileSize,
              fileSize > 0,
              fileSize <= maxBytes,
              let modifiedAt = values.contentModificationDate else {
            return nil
        }

        let sizeUInt = UInt64(fileSize)
        let pathKey = url.path

        if let cached = fileCacheLock.withLock({ state -> CachedTextEntry? in
            guard let entry = state.entries[pathKey],
                  entry.fileSize == sizeUInt,
                  entry.modifiedAt == modifiedAt else {
                return nil
            }
            return entry
        }) {
            return cached.extractedText
        }

        guard let data = try? Data(contentsOf: url) else {
            return nil
        }

        let extracted = extractor(data)
        let entry = CachedTextEntry(fileSize: sizeUInt, modifiedAt: modifiedAt, extractedText: extracted)

        fileCacheLock.withLock { state in
            if state.entries[pathKey] == nil {
                state.insertionOrder.append(pathKey)
            }
            state.entries[pathKey] = entry
            while state.insertionOrder.count > Self.maxCachedFileEntries {
                let oldestKey = state.insertionOrder.removeFirst()
                state.entries.removeValue(forKey: oldestKey)
            }
        }

        return extracted
    }

    private func readBoundedData(from url: URL, maxBytes: Int) -> Data? {
        guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true,
              let fileSize = values.fileSize,
              fileSize > 0,
              fileSize <= maxBytes else {
            return nil
        }
        return try? Data(contentsOf: url)
    }

    // MARK: - TOML Array Helpers

    private static func firstUnquotedClosingBracketIndex(in text: String) -> String.Index? {
        var inSingle = false
        var inDouble = false
        var escaped = false
        for idx in text.indices {
            let ch = text[idx]
            if escaped {
                escaped = false
                continue
            }
            if ch == "\\" && inDouble {
                escaped = true
                continue
            }
            if ch == "\"" && !inSingle {
                inDouble.toggle()
            } else if ch == "'" && !inDouble {
                inSingle.toggle()
            } else if ch == "]" && !inSingle && !inDouble {
                return idx
            }
        }
        return nil
    }

    private static func parseTOMLQuotedStrings(in text: String) -> [String] {
        var results: [String] = []
        var idx = text.startIndex

        while idx < text.endIndex {
            let ch = text[idx]
            if ch == "\"" || ch == "'" {
                let quote = ch
                var cursor = text.index(after: idx)
                var current = ""
                var escaped = false
                var closed = false

                while cursor < text.endIndex {
                    let c = text[cursor]
                    if escaped {
                        current.append(c)
                        escaped = false
                    } else if c == "\\" && quote == "\"" {
                        escaped = true
                    } else if c == quote {
                        closed = true
                        cursor = text.index(after: cursor)
                        break
                    } else {
                        current.append(c)
                    }
                    cursor = text.index(after: cursor)
                }

                if closed {
                    let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        results.append(trimmed)
                    }
                }
                idx = cursor
            } else {
                idx = text.index(after: idx)
            }
        }

        return results
    }
}

private extension String {
    var nilIfEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
