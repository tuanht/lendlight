import CableCore
import XCTest

final class SecretStoreTests: XCTestCase {
    private var parent: URL!
    private var folder: URL { parent.appending(path: "dev.lendlight.test") }
    private let data = Data([1, 2, 3])

    override func setUpWithError() throws {
        parent = FileManager.default.temporaryDirectory.appending(path: "SecretStoreTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try FileManager.default.removeItem(at: parent) }

    private func mode(_ url: URL) throws -> Int {
        try XCTUnwrap(FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int)
    }

    // MARK: The files

    func testKeepsWhatWasWritten() throws {
        XCTAssertNil(try KeyFolder(folder).read("identity"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "reading makes nothing")
        try KeyFolder(folder).write(data, as: "identity")
        XCTAssertEqual(try KeyFolder(folder).read("identity"), data)
        XCTAssertNil(try KeyFolder(folder).read("trusted"))
        try KeyFolder(folder).write(Data([4]), as: "identity")
        XCTAssertEqual(try KeyFolder(folder).read("identity"), Data([4]))
    }

    func testOnlyTheUserCanReadIt() throws {
        let store = KeyFolder(folder), file = folder.appending(path: "identity")
        try store.write(data, as: "identity")
        XCTAssertEqual(try mode(folder), 0o700)
        XCTAssertEqual(try mode(file), 0o600)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try store.write(data, as: "identity")
        XCTAssertEqual(try mode(folder), 0o700)
        XCTAssertEqual(try mode(file), 0o600)
    }

    func testIsLeftOutOfBackups() throws {
        try KeyFolder(folder).write(data, as: "identity")
        XCTAssertEqual(try URL(fileURLWithPath: folder.path).resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }

    /// Nil would make the app create a new key.
    func testAFileThatCannotBeReadIsAnError() throws {
        try KeyFolder(folder).write(data, as: "identity")
        let file = folder.appending(path: "identity").path
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file)
        XCTAssertThrowsError(try KeyFolder(folder).read("identity"))
    }

    // MARK: Moving out of the Keychain

    func testMovesOnce() throws {
        let old = OldStore(), new = MemoryStore(), store = MovingStore(from: old, to: new)
        try old.write(data, as: "identity")
        XCTAssertEqual(try store.read("identity"), data)
        XCTAssertEqual(try new.read("identity"), data)
        XCTAssertNil(try old.read("identity"))
        let reads = old.reads
        XCTAssertEqual(try store.read("identity"), data)
        XCTAssertEqual(old.reads, reads, "macOS could ask for the password")
    }

    func testNothingToMove() throws {
        let new = MemoryStore(), store = MovingStore(from: OldStore(), to: new)
        XCTAssertNil(try store.read("identity"))
        XCTAssertNil(try new.read("identity"))
    }

    func testWritesOnlyToTheNewPlace() throws {
        let old = OldStore(), new = MemoryStore()
        try MovingStore(from: old, to: new).write(data, as: "trusted")
        XCTAssertEqual(try new.read("trusted"), data)
        XCTAssertNil(try old.read("trusted"))
    }

    /// The user clicked Deny. A new key would make the other side ask again.
    func testARefusedReadMakesNoNewKey() throws {
        let old = OldStore(), new = MemoryStore()
        old.failsReading = true
        XCTAssertThrowsError(try Identity.loadOrCreate(name: "iMac", in: MovingStore(from: old, to: new)))
        XCTAssertNil(try new.read("identity"))
    }

    func testAnUnreadableNewPlaceDoesNotFallBack() throws {
        let old = OldStore(), new = OldStore()
        try old.write(data, as: "identity")
        new.failsReading = true
        XCTAssertThrowsError(try MovingStore(from: old, to: new).read("identity"))
        XCTAssertEqual(old.reads, 0)
    }

    func testAFailedMoveKeepsTheOldItem() throws {
        let old = OldStore(), new = OldStore()
        try old.write(data, as: "identity")
        new.failsWriting = true
        XCTAssertThrowsError(try MovingStore(from: old, to: new).read("identity"))
        XCTAssertEqual(try old.read("identity"), data)
    }

    func testAnOldItemThatStaysDoesNotMatter() throws {
        let old = OldStore(), new = MemoryStore()
        try old.write(data, as: "identity")
        old.failsRemoving = true
        XCTAssertEqual(try MovingStore(from: old, to: new).read("identity"), data)
        XCTAssertEqual(try new.read("identity"), data)
    }
}

private final class OldStore: RemovableStore, @unchecked Sendable {
    private let store = MemoryStore()
    private(set) var reads = 0
    var failsReading = false, failsWriting = false, failsRemoving = false

    func read(_ account: String) throws -> Data? {
        reads += 1
        if failsReading { throw CocoaError(.fileReadNoPermission) }
        return try store.read(account)
    }

    func write(_ data: Data, as account: String) throws {
        if failsWriting { throw CocoaError(.fileWriteNoPermission) }
        try store.write(data, as: account)
    }

    func remove(_ account: String) throws {
        if failsRemoving { throw CocoaError(.fileWriteNoPermission) }
        try store.remove(account)
    }
}
