import Foundation
import Testing
@testable import HarborCore

struct DirectoryListerTests {
    let dir: URL
    let fm = FileManager.default

    init() throws {
        dir = try makeTempDir()
        try "abc".write(to: dir.appendingPathComponent("b.txt"), atomically: true, encoding: .utf8)
        try fm.createDirectory(at: dir.appendingPathComponent("A"), withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent(".hidden"))
        try fm.createDirectory(at: dir.appendingPathComponent("app.app/Contents"), withIntermediateDirectories: true)
    }

    func item(_ items: [FileItem], _ name: String) -> FileItem? { items.first { $0.name == name } }

    @Test func listsWithMetadata() async throws {
        let items = try await DirectoryLister().list(dir, showHidden: false)
        #expect(Set(items.map(\.name)) == ["A", "app.app", "b.txt"])
        #expect(item(items, "b.txt")?.size == 3)
        #expect(item(items, "b.txt")?.modified != nil)
        #expect(item(items, "A")?.isDirectory == true)
        #expect(item(items, "A")?.size == nil)
        #expect(item(items, "app.app")?.isPackage == true)
        #expect(item(items, "b.txt")?.kind.isEmpty == false)
        let all = try await DirectoryLister().list(dir, showHidden: true)
        #expect(all.count == 4)
        #expect(item(all, ".hidden")?.isHidden == true)
    }

    @Test func listsBrokenSymlink() async throws {
        try fm.createSymbolicLink(atPath: dir.appendingPathComponent("dangling").path, withDestinationPath: "missing")
        try fm.createSymbolicLink(atPath: dir.appendingPathComponent("link").path, withDestinationPath: "A")
        let items = try await DirectoryLister().list(dir, showHidden: false)
        let dangling = try #require(item(items, "dangling"))
        #expect(dangling.isSymlink && dangling.isBrokenSymlink)
        let link = try #require(item(items, "link"))
        #expect(link.isSymlink && !link.isBrokenSymlink && link.isDirectory)
    }

    @Test func listingMissingFolderThrowsNotFound() async {
        await #expect(throws: ListingError.notFound) {
            try await DirectoryLister().list(dir.appendingPathComponent("nope"), showHidden: false)
        }
    }

    @Test func listingFileThrowsNotADirectory() async {
        await #expect(throws: ListingError.notADirectory) {
            try await DirectoryLister().list(dir.appendingPathComponent("b.txt"), showHidden: false)
        }
    }

    @Test func listingUnreadableFolderThrowsPermissionDenied() async throws {
        let locked = dir.appendingPathComponent("locked")
        try fm.createDirectory(at: locked, withIntermediateDirectories: true)
        try fm.setAttributes([.posixPermissions: 0o000], ofItemAtPath: locked.path)
        defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: locked.path) }
        await #expect(throws: ListingError.permissionDenied) {
            try await DirectoryLister().list(locked, showHidden: false)
        }
    }

    @Test func sortsNaturally() async throws {
        let d = try makeTempDir()
        for (n, size) in [("file10", 1), ("file2", 50), ("File1", 10)] {
            try Data(count: size).write(to: d.appendingPathComponent(n))
        }
        try fm.createDirectory(at: d.appendingPathComponent("folder"), withIntermediateDirectories: true)
        let items = try await DirectoryLister().list(d, showHidden: false)
        #expect(sortItems(items, by: SortOrder()).map(\.name) == ["File1", "file2", "file10", "folder"])
        let bySize = sortItems(items, by: SortOrder(key: .size, ascending: false)).map(\.name)
        #expect(bySize.first == "file2")
        #expect(bySize.last == "folder")
        #expect(sortItems(items, by: SortOrder(ascending: false)).first?.name == "folder")
    }

    @Test func lists10kQuickly() async throws {
        let d = try makeTempDir()
        for i in 0..<10_000 { fm.createFile(atPath: d.appendingPathComponent("f\(i)").path, contents: nil) }
        let start = ContinuousClock.now
        let items = try await DirectoryLister().list(d, showHidden: false)
        let elapsed = ContinuousClock.now - start
        #expect(items.count == 10_000)
        #expect(elapsed < .seconds(1))
    }
}

func waitFor(_ condition: @escaping @Sendable () -> Bool, timeout: Duration = .seconds(3)) async -> Bool {
    let deadline = ContinuousClock.now + timeout
    while ContinuousClock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(50))
    }
    return condition()
}

final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func bump() { lock.lock(); n += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return n }
}

@Test func watcherFiresOnCreateAndOnFolderRemoval() async throws {
    let parent = try makeTempDir()
    let dir = parent.appendingPathComponent("watched")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    let counter = Counter()
    let watcher = DirectoryWatcher(url: dir) { counter.bump() }
    watcher.start()
    defer { watcher.stop() }
    try await Task.sleep(for: .milliseconds(300))
    try Data().write(to: dir.appendingPathComponent("new.txt"))
    #expect(await waitFor { counter.value >= 1 })
    let before = counter.value
    try await Task.sleep(for: .milliseconds(300))
    try FileManager.default.removeItem(at: dir)
    #expect(await waitFor { counter.value > before })
}

@Test func watcherIgnoresChangesDeeperDown() async throws {
    let dir = try makeTempDir()
    let deep = dir.appendingPathComponent("a/b", isDirectory: true)
    try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
    let counter = Counter()
    let watcher = DirectoryWatcher(url: dir) { counter.bump() }
    watcher.start()
    defer { watcher.stop() }
    try await Task.sleep(for: .milliseconds(300))
    try Data().write(to: deep.appendingPathComponent("noise.txt"))
    try await Task.sleep(for: .milliseconds(800))
    #expect(counter.value == 0)
    try Data().write(to: dir.appendingPathComponent("shown.txt"))
    #expect(await waitFor { counter.value >= 1 })
}
