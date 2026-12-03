import Foundation
import Testing
@testable import HarborCore

@MainActor
struct PinStoreTests {
    let home: URL
    let file: URL

    init() throws {
        home = try makeTempDir()
        file = home.appendingPathComponent("pins.json")
    }

    func folder(_ name: String) throws -> URL {
        let url = home.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    @Test func seedsFavorites() {
        let store = PinStore(fileURL: file, home: home)
        #expect(store.groups.count == 1)
        #expect(store.groups[0].name == "Favorites")
        #expect(store.groups[0].pins.map(\.displayName) == ["Home", "Desktop", "Documents", "Downloads", "Applications"])
        #expect(store.groups[0].pins.map(\.symbol) == ["house", "desktopcomputer", "doc", "arrow.down.circle", "square.grid.2x2"])
        #expect(store.groups[0].pins.allSatisfy { $0.color == .blue })
    }

    @Test func persistsAcrossReload() throws {
        let store = PinStore(fileURL: file, home: home)
        let work = store.addGroup(name: "Work")
        let pin = try store.pin(try folder("Projects"), toGroup: work)
        store.updatePin(pin.id, displayName: "Code", symbol: nil, color: .orange)
        try store.save()
        let reloaded = PinStore(fileURL: file, home: home)
        #expect(reloaded.groups == store.groups)
        #expect(reloaded.groups[1].pins[0].displayName == "Code")
        #expect(reloaded.groups[1].pins[0].color == .orange)
    }

    @Test func pinningTwiceReturnsExisting() throws {
        let store = PinStore(fileURL: file, home: home)
        let url = try folder("Projects")
        let a = try store.pin(url)
        let count = store.groups[0].pins.count
        let b = try store.pin(url)
        #expect(a.id == b.id)
        #expect(store.groups[0].pins.count == count)
    }

    @Test func followsRenamedFolder() throws {
        let store = PinStore(fileURL: file, home: home)
        let pin = try store.pin(try folder("Old"))
        let new = home.appendingPathComponent("New")
        try FileManager.default.moveItem(at: home.appendingPathComponent("Old"), to: new)
        #expect(store.resolve(pin) == .available(URL(fileURLWithPath: new.path, isDirectory: true)))
        let updated = store.groups[0].pins.first { $0.id == pin.id }!
        #expect(updated.lastKnownPath == new.path)
    }

    @Test func missingFolderResolvesMissing() throws {
        let store = PinStore(fileURL: file, home: home)
        let pin = try store.pin(try folder("Gone"))
        try FileManager.default.removeItem(at: home.appendingPathComponent("Gone"))
        #expect(store.resolve(pin) == .missing)
        let other = try folder("Other")
        try store.relocate(pin.id, to: other)
        let relocated = store.groups[0].pins.first { $0.id == pin.id }!
        #expect(store.resolve(relocated) == .available(URL(fileURLWithPath: other.path, isDirectory: true)))
    }

    @Test func shortcutPinsAreFirstNineInOrder() throws {
        let store = PinStore(fileURL: file, home: home)
        try store.pin(try folder("F1"))
        try store.pin(try folder("F2"))        // Favorites now has 7
        let g = store.addGroup(name: "More")
        store.setCollapsed(g, true)
        for i in 1...5 { try store.pin(try folder("M\(i)"), toGroup: g) }
        let names = store.shortcutPins.map(\.displayName)
        #expect(names == ["Home", "Desktop", "Documents", "Downloads", "Applications", "F1", "F2", "M1", "M2"])
    }

    @Test func corruptFileIsBackedUp() throws {
        try "{garbage".write(to: file, atomically: true, encoding: .utf8)
        let store = PinStore(fileURL: file, home: home)
        #expect(store.groups[0].name == "Favorites")
        let backup = file.deletingLastPathComponent().appendingPathComponent("pins.json.bak")
        #expect(try String(contentsOf: backup, encoding: .utf8) == "{garbage")
    }

    @Test func groupEditing() throws {
        let store = PinStore(fileURL: file, home: home)
        let a = store.addGroup(name: "A")
        store.renameGroup(a, to: "Alpha")
        #expect(store.groups[1].name == "Alpha")
        store.moveGroups(from: IndexSet(integer: 1), to: 0)
        #expect(store.groups[0].name == "Alpha")
        let pin = try store.pin(try folder("X"), toGroup: a)
        store.movePin(pin.id, toGroup: store.groups[1].id, at: 0)
        #expect(store.groups[1].pins[0].id == pin.id)
        store.unpin(pin.id)
        #expect(!store.groups[1].pins.contains { $0.id == pin.id })
        store.removeGroup(a)
        #expect(store.groups.map(\.name) == ["Favorites"])
    }

    @Test func remotePinRoundTripsAndOldFileStillLoads() throws {
        let store = PinStore(fileURL: file, home: home)
        let loc = RemoteLocation(host: "example-host", path: "/srv/runs")
        let pin = try store.pin(loc.url)
        #expect(pin.remote == loc)
        #expect(pin.displayName == "runs")
        #expect(store.resolve(pin) == .available(loc.url))
        #expect(try store.pin(loc.url).id == pin.id)   // no duplicate
        let reloaded = PinStore(fileURL: file, home: home)
        #expect(reloaded.groups.flatMap(\.pins).contains { $0.remote == loc })

        // pins.json from before server pins existed: no "remote" key.
        let old = #"[{"id":"7C9E6679-7425-40DE-944B-E07FC1F90AE7","isCollapsed":false,"name":"Favorites","pins":[{"bookmark":"","color":"blue","displayName":"Home","id":"9C9E6679-7425-40DE-944B-E07FC1F90AE7","lastKnownPath":"/tmp","symbol":"house"}]}]"#
        try old.write(to: file, atomically: true, encoding: .utf8)
        let legacy = PinStore(fileURL: file, home: home)
        #expect(legacy.groups.first?.pins.first?.displayName == "Home")
        #expect(legacy.groups.first?.pins.first?.remote == nil)
    }

    @Test func existingFavoritesGetApplicationsOnce() throws {
        // A sidebar from before Applications was a favorite.
        let old = #"[{"id":"7C9E6679-7425-40DE-944B-E07FC1F90AE7","isCollapsed":false,"name":"Favorites","pins":[{"bookmark":"","color":"blue","displayName":"Home","id":"9C9E6679-7425-40DE-944B-E07FC1F90AE7","lastKnownPath":"/tmp","symbol":"house"}]}]"#
        try old.write(to: file, atomically: true, encoding: .utf8)
        let store = PinStore(fileURL: file, home: home)
        #expect(store.groups[0].pins.map(\.displayName) == ["Home", "Applications"])
        #expect(store.groups[0].pins[1].lastKnownPath == "/Applications")
        // Removed by the user: it stays removed.
        store.unpin(store.groups[0].pins[1].id)
        let reloaded = PinStore(fileURL: file, home: home)
        #expect(reloaded.groups[0].pins.map(\.displayName) == ["Home"])
    }

    @Test func applicationsIsNotAddedTwice() throws {
        let store = PinStore(fileURL: file, home: home)
        try store.save()
        try FileManager.default.removeItem(at: home.appendingPathComponent("pins.migrations"))
        let reloaded = PinStore(fileURL: file, home: home)
        #expect(reloaded.groups[0].pins.filter { $0.lastKnownPath == "/Applications" }.count == 1)
    }
}
