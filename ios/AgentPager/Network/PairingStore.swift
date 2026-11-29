import Foundation
import Security

enum PairingStoreError: Error, Equatable {
    case keychainFailure(OSStatus)
    case sequenceExhausted
    case corruptData
}

final class KeychainPairingStore: PhoneCredentialStore, @unchecked Sendable {
    private let service: String
    private let pairingAccount = "pairing-payload"
    private let sequenceAccount = "control-sequence"
    private let deviceIDAccount = "device-id"
    private let lock = NSLock()

    init(service: String = "com.agentgrid.mobile.pairing") {
        self.service = service
    }

    func load() async throws -> PairingPayload? {
        try lock.withLock {
            guard let data = try readData(account: pairingAccount) else {
                return nil
            }
            do {
                return try JSONDecoder().decode(PairingPayload.self, from: data)
            } catch {
                throw PairingStoreError.corruptData
            }
        }
    }

    func save(_ pairing: PairingPayload) async throws {
        try lock.withLock {
            let data = try JSONEncoder().encode(pairing)
            try writeData(data, account: pairingAccount)
        }
    }

    func clear() async throws {
        // 控制序号绑定设备身份，解除配对后仍需保持单调，避免被电脑端判为重放。
        try lock.withLock {
            try deleteData(account: pairingAccount)
        }
    }

    func reserveNextSequence() async throws -> UInt64 {
        try lock.withLock {
            let previous: UInt64
            if let data = try readData(account: sequenceAccount),
               let text = String(data: data, encoding: .utf8),
               let parsed = UInt64(text) {
                previous = parsed
            } else {
                previous = 0
            }
            guard previous < UInt64.max else {
                throw PairingStoreError.sequenceExhausted
            }
            let next = previous + 1
            try writeData(Data(String(next).utf8), account: sequenceAccount)
            return next
        }
    }

    func loadOrCreateDeviceID(fallback: String? = nil) -> String {
        lock.withLock {
            if let data = try? readData(account: deviceIDAccount),
               let existing = String(data: data, encoding: .utf8),
               !existing.isEmpty {
                return existing
            }
            let generated = fallback?.isEmpty == false
                ? fallback!
                : "agentgrid-ios-\(UUID().uuidString.lowercased())"
            try? writeData(Data(generated.utf8), account: deviceIDAccount)
            return generated
        }
    }

    // MARK: - Storage Primitives

    private func readData(account: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecSuccess {
            return result as? Data
        }
        if status == errSecItemNotFound {
            #if targetEnvironment(simulator)
            return readSimulatorFallback(account: account)
            #else
            return nil
            #endif
        }
        #if targetEnvironment(simulator)
        if status == errSecMissingEntitlement {
            return readSimulatorFallback(account: account)
        }
        #endif
        throw PairingStoreError.keychainFailure(status)
    }

    private func writeData(_ data: Data, account: String) throws {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(baseQuery as CFDictionary)
        var item = baseQuery
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        let status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecSuccess {
            return
        }
        #if targetEnvironment(simulator)
        if status == errSecMissingEntitlement {
            try writeSimulatorFallback(data, account: account)
            return
        }
        #endif
        throw PairingStoreError.keychainFailure(status)
    }

    private func deleteData(account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        let status = SecItemDelete(query as CFDictionary)
        #if targetEnvironment(simulator)
        deleteSimulatorFallback(account: account)
        if status == errSecMissingEntitlement {
            return
        }
        #endif
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw PairingStoreError.keychainFailure(status)
        }
    }

    #if targetEnvironment(simulator)
    /// 模拟器无签名构建会触发 errSecMissingEntitlement (-34018)，此时回退到沙盒目录。
    private func simulatorFallbackURL(account: String) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("AgentPagerCredentials", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(service).\(account).dat")
    }

    private func readSimulatorFallback(account: String) -> Data? {
        try? Data(contentsOf: simulatorFallbackURL(account: account))
    }

    private func writeSimulatorFallback(_ data: Data, account: String) throws {
        try data.write(to: simulatorFallbackURL(account: account), options: [.atomic])
    }

    private func deleteSimulatorFallback(account: String) {
        try? FileManager.default.removeItem(at: simulatorFallbackURL(account: account))
    }
    #endif
}
