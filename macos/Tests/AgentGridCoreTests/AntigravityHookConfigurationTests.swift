import Foundation
import Testing
@testable import AgentGridCore

@Test("AntigravityHookConfiguration 支持安装、备份、卸载与恢复")
func antigravityHookConfigurationLifecycle() throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("agentpager-agy-config-\(UUID().uuidString)", isDirectory: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let hooksURL = tempDir.appendingPathComponent("hooks.json")
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    let original = Data("{\"custom\":{\"Stop\":[{\"type\":\"command\",\"command\":\"echo hi\"}]}}\n".utf8)
    try original.write(to: hooksURL)

    let config = AntigravityHookConfiguration(hooksURL: hooksURL)
    #expect(!config.isInstalled())

    let command = AntigravityHookInstaller.hookCommand(for: "/tmp/AgentPagerHooks")
    let installChange = try config.install(command: command, now: Date(timeIntervalSince1970: 1_700_000_000))
    #expect(installChange.changed)
    #expect(installChange.backupURL != nil)
    #expect(config.isInstalled())

    let uninstallChange = try config.uninstall(now: Date(timeIntervalSince1970: 1_700_000_100))
    #expect(uninstallChange.changed)
    #expect(!config.isInstalled())
    #expect(FileManager.default.fileExists(atPath: hooksURL.path))

    let restoreChange = try config.restoreLatestBackup(now: Date(timeIntervalSince1970: 1_700_000_200))
    #expect(restoreChange.changed)
}
