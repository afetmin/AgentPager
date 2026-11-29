import Foundation

/// 解析 Antigravity 全局配置目录。
///
/// 优先级：`ANTIGRAVITY_CONFIG_DIR` 环境变量 > `~/.gemini/config`。
public enum AntigravityConfigDirectory {
    public static func resolved(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let envPath = environment["ANTIGRAVITY_CONFIG_DIR"], !envPath.isEmpty {
            return URL(fileURLWithPath: (envPath as NSString).expandingTildeInPath, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".gemini", isDirectory: true)
            .appendingPathComponent("config", isDirectory: true)
    }
}

/// 写入 Antigravity `hooks.json` 的配置入口。
///
/// 与 `ClaudeHookConfiguration` 对齐：保留用户既有命名 Hook、改写前自动备份、
/// 支持恢复最近一次备份。
public struct AntigravityHookConfiguration: Sendable {
    public let hooksURL: URL

    public init(hooksURL: URL? = nil) {
        self.hooksURL = hooksURL ?? AntigravityConfigDirectory.resolved()
            .appendingPathComponent("hooks.json")
    }

    public func isInstalled() -> Bool {
        AntigravityHookInstaller.isInstalled(
            data: try? Data(contentsOf: hooksURL)
        )
    }

    public func install(
        command: String,
        now: Date = .now
    ) throws -> HookConfigurationChange {
        let existing = try? Data(contentsOf: hooksURL)
        let mutation = try AntigravityHookInstaller.install(
            existingData: existing,
            command: command
        )
        guard mutation.changed, let contents = mutation.contents else {
            return HookConfigurationChange(changed: false)
        }

        try createParentDirectory()
        let backupURL = try backup(
            existing,
            prefix: "hooks.json.agentpager-antigravity-backup",
            now: now
        )
        try contents.write(to: hooksURL, options: .atomic)
        return HookConfigurationChange(
            changed: true,
            backupURL: backupURL
        )
    }

    public func uninstall(
        now: Date = .now
    ) throws -> HookConfigurationChange {
        let existing = try? Data(contentsOf: hooksURL)
        let mutation = try AntigravityHookInstaller.uninstall(existingData: existing)
        guard mutation.changed else {
            return HookConfigurationChange(changed: false)
        }

        let backupURL = try backup(
            existing,
            prefix: "hooks.json.agentpager-antigravity-backup",
            now: now
        )
        if let contents = mutation.contents {
            try createParentDirectory()
            try contents.write(to: hooksURL, options: .atomic)
        } else if FileManager.default.fileExists(atPath: hooksURL.path) {
            try FileManager.default.removeItem(at: hooksURL)
        }
        return HookConfigurationChange(
            changed: true,
            backupURL: backupURL
        )
    }

    public func restoreLatestBackup(
        now: Date = .now
    ) throws -> HookConfigurationChange {
        guard let backupURL = latestBackupURL() else {
            return HookConfigurationChange(changed: false)
        }
        let restored = try Data(contentsOf: backupURL)
        let existing = try? Data(contentsOf: hooksURL)
        guard restored != existing else {
            return HookConfigurationChange(changed: false)
        }

        try createParentDirectory()
        let recoveryURL = try backup(
            existing,
            prefix: "hooks.json.agentpager-antigravity-before-restore",
            now: now
        )
        try restored.write(to: hooksURL, options: .atomic)
        return HookConfigurationChange(
            changed: true,
            backupURL: recoveryURL
        )
    }

    private func createParentDirectory() throws {
        try FileManager.default.createDirectory(
            at: hooksURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }

    private func backup(
        _ data: Data?,
        prefix: String,
        now: Date
    ) throws -> URL? {
        guard let data else { return nil }
        let baseURL = hooksURL.deletingLastPathComponent()
            .appendingPathComponent("\(prefix)-\(Int(now.timeIntervalSince1970))")
        var url = baseURL
        var suffix = 1
        while FileManager.default.fileExists(atPath: url.path) {
            url = URL(fileURLWithPath: "\(baseURL.path)-\(suffix)")
            suffix += 1
        }
        try data.write(to: url, options: .atomic)
        return url
    }

    private func latestBackupURL() -> URL? {
        let directory = hooksURL.deletingLastPathComponent()
        let prefix = "hooks.json.agentpager-antigravity-backup-"
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }
        return files
            .filter { $0.lastPathComponent.hasPrefix(prefix) }
            .max { lhs, rhs in
                let lhsDate = try? lhs.resourceValues(
                    forKeys: [.contentModificationDateKey]
                ).contentModificationDate
                let rhsDate = try? rhs.resourceValues(
                    forKeys: [.contentModificationDateKey]
                ).contentModificationDate
                if lhsDate == rhsDate {
                    return lhs.lastPathComponent < rhs.lastPathComponent
                }
                return (lhsDate ?? .distantPast) < (rhsDate ?? .distantPast)
            }
    }
}
