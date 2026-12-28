import Foundation
import Security

/// Where a computer keeps its own key and the keys it trusts.
public protocol SecretStore: Sendable {
    /// Returns nil only when nothing was ever saved.
    func read(_ account: String) throws -> Data?
    func write(_ data: Data, as account: String) throws
}

/// The login Keychain. Only the two apps get one, so tests and tools can't touch it by accident.
public struct Keychain: SecretStore {
    public struct Failure: Error, CustomStringConvertible {
        let status: OSStatus
        public var description: String {
            "\(SecCopyErrorMessageString(status, nil) as String? ?? "unknown error") (\(status))"
        }
    }

    private let service: String

    public init?(bundleIdentifier: String?) {
        guard let bundleIdentifier, ["dev.lendlight.sender", "dev.lendlight.receiver"].contains(bundleIdentifier) else { return nil }
        service = bundleIdentifier
    }

    public func read(_ account: String) throws -> Data? {
        var query = item(account)
        query[kSecReturnData] = true
        var found: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &found)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = found as? Data else { throw Failure(status: status) }
        return data
    }

    public func write(_ data: Data, as account: String) throws {
        var status = SecItemUpdate(item(account) as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            status = SecItemAdd(item(account).merging([kSecValueData: data]) { $1 } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw Failure(status: status) }
    }

    private func item(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }
}

/// Forgets everything when the app ends. For tests, and for runs over loopback.
public final class MemoryStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]

    public init() {}

    public func read(_ account: String) throws -> Data? {
        lock.withLock { items[account] }
    }

    public func write(_ data: Data, as account: String) throws {
        lock.withLock { items[account] = data }
    }
}
