import Darwin
import Foundation

/// Status report from inspecting an isolated CLI profile directory on disk.
/// Strictly checks file existence/timestamps and Claude's non-secret `.claude.json` metadata;
/// never reads token or credential file contents.
public struct ProfileDirectoryStatus: Equatable, Sendable {
    public let exists: Bool
    public let hasAuthArtifacts: Bool
    public let hasConfirmedSignIn: Bool
    public let detectedAccountEmail: String?
    public let detectedPlanName: String?
    public let latestModificationDate: Date?

    public init(
        exists: Bool,
        hasAuthArtifacts: Bool,
        hasConfirmedSignIn: Bool = false,
        detectedAccountEmail: String? = nil,
        detectedPlanName: String? = nil,
        latestModificationDate: Date? = nil
    ) {
        self.exists = exists
        self.hasAuthArtifacts = hasAuthArtifacts
        self.hasConfirmedSignIn = hasConfirmedSignIn
        self.detectedAccountEmail = detectedAccountEmail
        self.detectedPlanName = detectedPlanName
        self.latestModificationDate = latestModificationDate
    }
}

/// Manages isolated profile directories and the optional `active-profile.sh` shell hook
/// for non-destructive Easy Switch across CLI accounts.
public struct AccountSwitchService: Sendable {
    public static let shellHookStartMarker = "# >>> AIStatsBar Easy Switch >>>"
    public static let shellHookEndMarker = "# <<< AIStatsBar Easy Switch <<<"

    public let baseDirectoryURL: URL

    public init(baseDirectoryURL: URL? = nil) {
        if let baseDirectoryURL {
            self.baseDirectoryURL = baseDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support", isDirectory: true)
            self.baseDirectoryURL = appSupport.appendingPathComponent("AIStatsBar", isDirectory: true)
        }
    }

    public var profilesRootURL: URL {
        baseDirectoryURL.appendingPathComponent("Profiles", isDirectory: true)
    }

    public var activeShellProfileURL: URL {
        baseDirectoryURL.appendingPathComponent("active-profile.sh", isDirectory: false)
    }

    public var defaultShellRCURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".zshrc", isDirectory: false)
    }

    public var shellSourceSnippet: String {
        let defaultAppSupport = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/AIStatsBar/active-profile.sh")
            .standardizedFileURL
            .path
        let actualPath = activeShellProfileURL.standardizedFileURL.path
        if actualPath == defaultAppSupport {
            return "source \"$HOME/Library/Application Support/AIStatsBar/active-profile.sh\""
        }
        return "source \(Self.shellSingleQuote(actualPath))"
    }

    public var guardedShellSourceLine: String {
        let defaultAppSupport = URL(fileURLWithPath: NSHomeDirectory())
            .appendingPathComponent("Library/Application Support/AIStatsBar/active-profile.sh")
            .standardizedFileURL
            .path
        let actualPath = activeShellProfileURL.standardizedFileURL.path
        if actualPath == defaultAppSupport {
            return "[ -f \"$HOME/Library/Application Support/AIStatsBar/active-profile.sh\" ] && source \"$HOME/Library/Application Support/AIStatsBar/active-profile.sh\""
        }
        let quoted = Self.shellSingleQuote(actualPath)
        return "[ -f \(quoted) ] && source \(quoted)"
    }

    /// Returns whether the Easy Switch source hook is already installed in the given shell RC file.
    public func isShellHookInstalled(in rcURL: URL? = nil) -> Bool {
        let target = rcURL ?? defaultShellRCURL
        guard let content = try? String(contentsOf: target, encoding: .utf8) else {
            return false
        }
        return content.contains(Self.shellHookStartMarker) || content.contains("active-profile.sh")
    }

    /// Idempotently appends the guarded Easy Switch source hook block to `~/.zshrc` (or `rcURL`),
    /// preserving any existing symlink target and file permissions.
    public func installShellHook(in rcURL: URL? = nil) throws {
        let target = rcURL ?? defaultShellRCURL
        let fileManager = FileManager.default

        if !fileManager.fileExists(atPath: activeShellProfileURL.path) {
            _ = try writeActiveShellProfile(activeProfilesByProvider: [:])
        }

        let writeTarget = fileManager.fileExists(atPath: target.path)
            ? target.resolvingSymlinksInPath()
            : target

        let existing: String
        let existingPermissions: Int?
        if fileManager.fileExists(atPath: writeTarget.path) {
            existing = try String(contentsOf: writeTarget, encoding: .utf8)
            existingPermissions = (try? fileManager.attributesOfItem(atPath: writeTarget.path)[.posixPermissions]) as? Int
        } else {
            existing = ""
            existingPermissions = nil
        }

        if existing.contains(Self.shellHookStartMarker) || existing.contains("active-profile.sh") {
            return
        }

        let block = [
            Self.shellHookStartMarker,
            guardedShellSourceLine,
            Self.shellHookEndMarker
        ].joined(separator: "\n")

        let updated: String
        if existing.isEmpty {
            updated = block + "\n"
        } else if existing.hasSuffix("\n\n") {
            updated = existing + block + "\n"
        } else if existing.hasSuffix("\n") {
            updated = existing + "\n" + block + "\n"
        } else {
            updated = existing + "\n\n" + block + "\n"
        }

        try fileManager.createDirectory(at: writeTarget.deletingLastPathComponent(), withIntermediateDirectories: true)
        try updated.write(to: writeTarget, atomically: true, encoding: .utf8)
        if let existingPermissions {
            try? fileManager.setAttributes([.posixPermissions: existingPermissions], ofItemAtPath: writeTarget.path)
        }
    }

    /// Removes the Easy Switch hook block (and any legacy `AIStatsBar/active-profile.sh` lines) from `~/.zshrc` (or `rcURL`),
    /// preserving any existing symlink target and file permissions.
    public func uninstallShellHook(in rcURL: URL? = nil) throws {
        let target = rcURL ?? defaultShellRCURL
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: target.path) else {
            return
        }

        let writeTarget = target.resolvingSymlinksInPath()
        guard fileManager.fileExists(atPath: writeTarget.path) else {
            return
        }
        let existingPermissions = (try? fileManager.attributesOfItem(atPath: writeTarget.path)[.posixPermissions]) as? Int

        let existing = try String(contentsOf: writeTarget, encoding: .utf8)
        let lines = existing.components(separatedBy: "\n")
        var kept: [String] = []
        var insideBlock = false
        var removedAny = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == Self.shellHookStartMarker {
                insideBlock = true
                removedAny = true
                if kept.last?.isEmpty == true {
                    kept.removeLast()
                }
                continue
            }
            if insideBlock {
                if trimmed == Self.shellHookEndMarker {
                    insideBlock = false
                }
                continue
            }
            if line.contains("AIStatsBar/active-profile.sh") {
                removedAny = true
                continue
            }
            kept.append(line)
        }

        guard removedAny else { return }

        while kept.last?.isEmpty == true {
            kept.removeLast()
        }

        let updated = kept.isEmpty ? "" : (kept.joined(separator: "\n") + "\n")
        try updated.write(to: writeTarget, atomically: true, encoding: .utf8)
        if let existingPermissions {
            try? fileManager.setAttributes([.posixPermissions: existingPermissions], ofItemAtPath: writeTarget.path)
        }
    }

    /// Deletes `path` only if it is a non-symlink directory strictly inside AIStatsBar's own `Profiles` directory.
    public func removeManagedProfileDirectoryIfOwned(_ path: String) {
        let expanded = (path as NSString).expandingTildeInPath
        guard !expanded.isEmpty else { return }
        let targetURL = URL(fileURLWithPath: expanded)
        if let values = try? targetURL.resourceValues(forKeys: [.isSymbolicLinkKey]),
           values.isSymbolicLink == true {
            return
        }

        let standardizedTarget = targetURL.standardizedFileURL.path
        let standardizedRoot = profilesRootURL.standardizedFileURL.path
        let standardizedPrefix = standardizedRoot.hasSuffix("/") ? standardizedRoot : standardizedRoot + "/"
        guard standardizedTarget.hasPrefix(standardizedPrefix), standardizedTarget != standardizedRoot else {
            return
        }

        let resolvedTarget = targetURL.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedRoot = profilesRootURL.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedPrefix = resolvedRoot.hasSuffix("/") ? resolvedRoot : resolvedRoot + "/"
        guard resolvedTarget.hasPrefix(resolvedPrefix), resolvedTarget != resolvedRoot else {
            return
        }

        try? FileManager.default.removeItem(atPath: resolvedTarget)
    }

    /// Validates that a user-selected custom profile folder is not `/`, the user's home directory, or a system directory.
    public static func isSafeCustomProfileDirectory(_ path: String) -> Bool {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let expanded = (trimmed as NSString).expandingTildeInPath
        guard !expanded.isEmpty else { return false }

        let targetURL = URL(fileURLWithPath: expanded)
        let standardized = targetURL.standardizedFileURL.path
        let resolved = targetURL.resolvingSymlinksInPath().standardizedFileURL.path

        guard standardized != "/", resolved != "/" else {
            return false
        }

        let homeURL = FileManager.default.homeDirectoryForCurrentUser
        let homeStandardized = homeURL.standardizedFileURL.path
        let homeResolved = homeURL.resolvingSymlinksInPath().standardizedFileURL.path
        let nsHomeResolved = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().standardizedFileURL.path

        if standardized == homeStandardized || resolved == homeResolved || resolved == nsHomeResolved {
            return false
        }

        let forbiddenPrefixes = [
            "/System",
            "/Library",
            "/Applications",
            "/usr",
            "/bin",
            "/sbin",
            "/etc",
            "/private/etc",
            "/dev",
            "/cores"
        ]

        for candidate in [standardized, resolved] {
            for prefix in forbiddenPrefixes {
                if candidate == prefix || candidate.hasPrefix(prefix + "/") {
                    return false
                }
            }
            if candidate == "/var" || candidate == "/private/var" {
                return false
            }
            if candidate.hasPrefix("/var/") && !candidate.hasPrefix("/var/folders/") {
                return false
            }
            if candidate.hasPrefix("/private/var/") && !candidate.hasPrefix("/private/var/folders/") {
                return false
            }
        }

        return true
    }

    /// Writes an owner-only (`0700`) temporary `.command` script for opening in `Terminal.app`
    /// without AppleEvents permissions, pruning any stale scripts older than 1 hour.
    public func createTemporaryTerminalCommandFile(
        command: String,
        title: String,
        subtitle: String? = "Complete sign-in in your browser, then you can close this window.",
        workingDirectory: String? = nil,
        fallbackPATH: String = ProcessRunner.defaultEnvironment()["PATH"] ?? ""
    ) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: baseDirectoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: baseDirectoryURL.path)

        let tmpDir = baseDirectoryURL.appendingPathComponent("tmp", isDirectory: true)
        try fileManager.createDirectory(
            at: tmpDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tmpDir.path)

        let now = Date()
        if let existingFiles = try? fileManager.contentsOfDirectory(
            at: tmpDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .creationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for fileURL in existingFiles where fileURL.pathExtension.lowercased() == "command" {
                let values = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey, .creationDateKey])
                if let fileDate = values?.contentModificationDate ?? values?.creationDate,
                   now.timeIntervalSince(fileDate) > 3600 {
                    try? fileManager.removeItem(at: fileURL)
                }
            }
        }

        let scriptURL = tmpDir.appendingPathComponent("signin-\(UUID().uuidString.lowercased()).command", isDirectory: false)
        var lines: [String] = [
            "#!/bin/zsh -l",
            "trap 'rm -f \"$0\"' EXIT"
        ]

        let trimmedFallback = fallbackPATH.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedFallback.isEmpty {
            lines.append("export PATH=\"$PATH:\"\(Self.shellSingleQuote(trimmedFallback))")
        }

        lines.append(contentsOf: [
            "clear",
            "printf '%s\\n' \(Self.shellSingleQuote(title))"
        ])

        if let trimmedSubtitle = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines),
           !trimmedSubtitle.isEmpty {
            lines.append("printf '%s\\n\\n' \(Self.shellSingleQuote(trimmedSubtitle))")
        } else {
            lines.append("printf '\\n'")
        }

        if let rawWorkingDir = workingDirectory?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawWorkingDir.isEmpty {
            let expandedWorkingDir = (rawWorkingDir as NSString).expandingTildeInPath
            lines.append("cd \(Self.shellSingleQuote(expandedWorkingDir)) || exit 1")
        }

        lines.append(contentsOf: [
            command,
            "exit_code=$?",
            "if [ $exit_code -ne 0 ]; then",
            "  printf '\\n%s\\n' \"Command exited with code $exit_code. Press Enter to close...\"",
            "  read -r",
            "fi"
        ])

        let content = lines.joined(separator: "\n") + "\n"
        try Self.writePrivateFile(content, to: scriptURL, permissions: 0o700)
        return scriptURL
    }

    /// Returns whether Easy Switch supports isolated CLI profile switching for `providerID`.
    public static func supportsCLIEasySwitch(for providerID: ProviderID) -> Bool {
        providerID == .claude || providerID == .codex
    }

    /// Launches the system-default CLI session while explicitly clearing any active Easy Switch override.
    public static func primaryTerminalLaunchCommand(for providerID: ProviderID) -> String? {
        switch providerID {
        case .claude:
            return "env -u CLAUDE_CONFIG_DIR claude"
        case .codex:
            return "env -u CODEX_HOME codex"
        default:
            return nil
        }
    }

    /// Shell snippet that restores the system-default CLI session in an already-open terminal tab.
    public static func primaryShellResetCommand(for providerID: ProviderID) -> String? {
        switch providerID {
        case .claude:
            return "unset CLAUDE_CONFIG_DIR"
        case .codex:
            return "unset CODEX_HOME"
        default:
            return nil
        }
    }

    /// Suggests the next non-colliding fallback account label (e.g., `"Account 2"`, `"Account 3"`).
    public static func suggestNextAccountLabel(
        existingLabels: [String],
        defaultPrefix: String = "Account"
    ) -> String {
        let normalized = Set(
            existingLabels
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                .filter { !$0.isEmpty }
        )
        var index = max(2, normalized.count + 1)
        while true {
            let candidate = "\(defaultPrefix) \(index)"
            if !normalized.contains(candidate.lowercased()) {
                return candidate
            }
            index += 1
        }
    }

    /// Returns whether `label` is an auto-generated placeholder such as `"Account"` or `"Account 2"`.
    public static func isDefaultPlaceholderLabel(_ label: String) -> Bool {
        let lowered = label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if lowered == "account" {
            return true
        }
        guard lowered.hasPrefix("account") else {
            return false
        }
        let suffix = lowered.dropFirst("account".count).trimmingCharacters(in: .whitespaces)
        guard !suffix.isEmpty else {
            return false
        }
        return suffix.allSatisfy { $0.isASCII && $0.isNumber }
    }

    /// Wraps an arbitrary string safely for POSIX shells using single quotes.
    public static func shellSingleQuote(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "'", with: "'\\''")
        return "'\(escaped)'"
    }

    /// Creates an isolated directory for a managed profile with owner-only (`0700`) permissions.
    public func createProfileDirectory(
        for kind: ManagedAccountKind,
        label: String,
        id: UUID
    ) throws -> String {
        let sanitizedLabel = Self.sanitizeDirectoryComponent(label)
        let shortID = String(id.uuidString.prefix(8)).lowercased()
        let folderName = sanitizedLabel.isEmpty ? shortID : "\(sanitizedLabel)-\(shortID)"

        let providerDir = profilesRootURL.appendingPathComponent(kind.providerID.rawValue, isDirectory: true)
        let profileDir = providerDir.appendingPathComponent(folderName, isDirectory: true)

        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: providerDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.createDirectory(
            at: profileDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: profileDir.path)

        return profileDir.standardizedFileURL.path
    }

    /// Writes `active-profile.sh` atomically (`0600`) so sourced shells inherit the selected
    /// `CLAUDE_CONFIG_DIR` / `CODEX_HOME`, or `unset`s them when reset to system defaults.
    @discardableResult
    public func writeActiveShellProfile(
        activeProfilesByProvider: [ProviderID: ManagedAccountProfile]
    ) throws -> URL {
        let fileManager = FileManager.default
        try fileManager.createDirectory(
            at: baseDirectoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        var lines: [String] = [
            "# Generated by AIStatsBar Easy Switch",
            "# Source this file from ~/.zshrc if you want new terminals to follow AIStatsBar's active CLI profile."
        ]

        for kind in ManagedAccountKind.allCases {
            if let profile = activeProfilesByProvider[kind.providerID],
               profile.kind == kind,
               !profile.normalizedDirectoryPath.isEmpty {
                lines.append("export \(kind.environmentVariableName)=\(Self.shellSingleQuote(profile.normalizedDirectoryPath))")
            } else {
                lines.append("unset \(kind.environmentVariableName)")
            }
        }

        let content = lines.joined(separator: "\n") + "\n"
        try Self.writePrivateFile(content, to: activeShellProfileURL, permissions: 0o600)
        return activeShellProfileURL
    }

    private static func writePrivateFile(
        _ content: String,
        to url: URL,
        permissions: mode_t
    ) throws {
        let fileManager = FileManager.default
        let parentDir = url.deletingLastPathComponent()
        try fileManager.createDirectory(
            at: parentDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parentDir.path)

        let tmpURL = parentDir.appendingPathComponent(
            ".\(url.lastPathComponent).\(UUID().uuidString.lowercased()).tmp",
            isDirectory: false
        )

        let fd = Darwin.open(tmpURL.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, permissions)
        guard fd >= 0 else {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(errno),
                userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(errno))]
            )
        }

        var shouldUnlinkTemp = true
        defer {
            if shouldUnlinkTemp {
                _ = Darwin.unlink(tmpURL.path)
            }
        }

        let bytes = Array(content.utf8)
        var writeErrorCode: Int32?

        bytes.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.baseAddress else { return }
            var totalWritten = 0
            while totalWritten < bytes.count {
                let ptr = basePtr.advanced(by: totalWritten)
                let written = Darwin.write(fd, ptr, bytes.count - totalWritten)
                if written < 0 {
                    if errno == EINTR {
                        continue
                    }
                    writeErrorCode = errno
                    break
                }
                totalWritten += written
            }
        }

        if writeErrorCode == nil && Darwin.fchmod(fd, permissions) != 0 {
            writeErrorCode = errno
        }

        let closeResult = Darwin.close(fd)
        if writeErrorCode == nil && closeResult != 0 {
            writeErrorCode = errno
        }

        if let writeErrorCode {
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(writeErrorCode),
                userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(writeErrorCode))]
            )
        }

        guard Darwin.rename(tmpURL.path, url.path) == 0 else {
            let err = errno
            throw NSError(
                domain: NSPOSIXErrorDomain,
                code: Int(err),
                userInfo: [NSLocalizedDescriptionKey: String(cString: strerror(err))]
            )
        }
        shouldUnlinkTemp = false
    }

    /// Inspects directory, auth artifact existence/timestamps, and Claude's non-secret `.claude.json` email.
    public func inspectProfileDirectory(_ path: String, kind: ManagedAccountKind) -> ProfileDirectoryStatus {
        let expanded = (path as NSString).expandingTildeInPath
        guard !expanded.isEmpty else {
            return ProfileDirectoryStatus(exists: false, hasAuthArtifacts: false)
        }
        let dirURL = URL(fileURLWithPath: expanded).standardizedFileURL
        var isDirectory: ObjCBool = false
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: dirURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return ProfileDirectoryStatus(exists: false, hasAuthArtifacts: false)
        }

        let artifactNames: [String]
        switch kind {
        case .claudeConfigDir:
            artifactNames = [".claude.json", "settings.json", "projects", ".credentials.json"]
        case .codexHome:
            artifactNames = ["auth.json", "config.toml"]
        }

        var hasArtifacts = false
        var latestModificationDate: Date?
        for name in artifactNames {
            let itemURL = dirURL.appendingPathComponent(name)
            if fileManager.fileExists(atPath: itemURL.path) {
                hasArtifacts = true
                if let attrs = try? fileManager.attributesOfItem(atPath: itemURL.path),
                   let modDate = attrs[.modificationDate] as? Date {
                    if let currentLatest = latestModificationDate {
                        if modDate > currentLatest {
                            latestModificationDate = modDate
                        }
                    } else {
                        latestModificationDate = modDate
                    }
                }
            }
        }

        switch kind {
        case .codexHome:
            let hasAuthJSON = fileManager.fileExists(atPath: dirURL.appendingPathComponent("auth.json").path)
            return ProfileDirectoryStatus(
                exists: true,
                hasAuthArtifacts: hasArtifacts,
                hasConfirmedSignIn: hasAuthJSON,
                detectedAccountEmail: nil,
                latestModificationDate: latestModificationDate
            )

        case .claudeConfigDir:
            let hasCredentialsFile = fileManager.fileExists(
                atPath: dirURL.appendingPathComponent(".credentials.json").path
            )
            let metadata = ClaudeAccountMetadataReader.read(fromConfigDirectoryPath: dirURL.path)
            let detectedEmail = metadata?.emailAddress
            let detectedPlanName = metadata?.planName

            let hasConfirmedSignIn = hasCredentialsFile || (detectedEmail != nil)
            return ProfileDirectoryStatus(
                exists: true,
                hasAuthArtifacts: hasArtifacts,
                hasConfirmedSignIn: hasConfirmedSignIn,
                detectedAccountEmail: detectedEmail,
                detectedPlanName: detectedPlanName,
                latestModificationDate: latestModificationDate
            )
        }
    }

    private static func sanitizeDirectoryComponent(_ raw: String) -> String {
        let lowered = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let mapped = lowered.unicodeScalars.map { scalar -> Character in
            if CharacterSet.alphanumerics.contains(scalar) {
                return Character(scalar)
            }
            if scalar == "-" || scalar == "_" {
                return Character(scalar)
            }
            return "-"
        }
        let collapsed = String(mapped)
            .replacingOccurrences(of: "--", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        return String(collapsed.prefix(32))
    }
}
