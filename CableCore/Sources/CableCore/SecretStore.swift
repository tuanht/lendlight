import Foundation
import Security

/// Where a computer keeps its own key and the keys it trusts.
public protocol SecretStore: Sendable {
    /// Returns nil only when nothing was ever saved.
    func read(_ account: String) throws -> Data?
    func write(_ data: Data, as account: String) throws
}

/// A store that another one takes over from.
public protocol RemovableStore: SecretStore {
    /// Does nothing if it isn't there.
    func remove(_ account: String) throws
}

/// Only the two apps reach their keys, so tests and tools can't touch them by accident.
private func isApp(_ bundleIdentifier: String) -> Bool {
    ["dev.lendlight.sender", "dev.lendlight.receiver"].contains(AppIdentifier.release(bundleIdentifier))
}

/// One file for each account, which only this user can read. The Keychain would ask for the password after every update:
/// without a Team ID, it knows an app only by the hash of one build.
public struct KeyFolder: SecretStore {
    private let folder: URL

    public init(_ folder: URL) { self.folder = folder }

    /// In Application Support.
    public init?(bundleIdentifier: String?) {
        guard let bundleIdentifier, isApp(bundleIdentifier) else { return nil }
        self.init(URL.applicationSupportDirectory.appending(path: bundleIdentifier, directoryHint: .isDirectory))
    }

    public func read(_ account: String) throws -> Data? {
        do {
            return try Data(contentsOf: file(account))
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
    }

    public func write(_ data: Data, as account: String) throws {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        // Before the file, which is open to others for a moment.
        try files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        var values = URLResourceValues(), folder = folder
        values.isExcludedFromBackup = true
        try folder.setResourceValues(values)
        try data.write(to: file(account), options: .atomic)
        try files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file(account).path)
    }

    private func file(_ account: String) -> URL { folder.appending(path: account, directoryHint: .notDirectory) }
}

/// Takes each account over from an old store the first time it is read.
public struct MovingStore: SecretStore {
    private let old: RemovableStore, new: SecretStore

    public init(from old: RemovableStore, to new: SecretStore) {
        self.old = old
        self.new = new
    }

    public func read(_ account: String) throws -> Data? {
        if let data = try new.read(account) { return data }
        guard let data = try old.read(account) else { return nil }
        try new.write(data, as: account)
        do { try old.remove(account) } catch { log("the old copy of \(account) stays in the Keychain: \(error)") }
        return data
    }

    public func write(_ data: Data, as account: String) throws { try new.write(data, as: account) }
}

/// The login Keychain, where the apps kept their keys up to version 0.9.0.
public struct Keychain: RemovableStore {
    public struct Failure: Error, CustomStringConvertible {
        let status: OSStatus
        public var description: String {
            "\(SecCopyErrorMessageString(status, nil) as String? ?? "unknown error") (\(status))"
        }
    }

    private let service: String

    public init?(bundleIdentifier: String?) {
        guard let bundleIdentifier, isApp(bundleIdentifier) else { return nil }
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

    public func remove(_ account: String) throws {
        let status = SecItemDelete(item(account) as CFDictionary)
        guard [errSecSuccess, errSecItemNotFound].contains(status) else { throw Failure(status: status) }
    }

    private func item(_ account: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: account]
    }
}

/// Forgets everything when the app ends. For tests, and for runs over loopback.
public final class MemoryStore: RemovableStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: Data] = [:]

    public init() {}

    public func read(_ account: String) throws -> Data? {
        lock.withLock { items[account] }
    }

    public func write(_ data: Data, as account: String) throws {
        lock.withLock { items[account] = data }
    }

    public func remove(_ account: String) throws {
        lock.withLock { items[account] = nil }
    }
}
