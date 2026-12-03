import Foundation

/// Copy, move, rename, duplicate, new folder and Trash — all recorded for undo.
/// Replacing an item always sends the old one to the Trash first.
public actor FileOperations {
    let fm: FileManager
    let trasher: Trasher

    public init(fileManager: FileManager = .default, trasher: Trasher = SystemTrasher()) {
        self.fm = fileManager
        self.trasher = trasher
    }

    /// Per-operation state shared across recursion (merge).
    final class TransferContext {
        let mode: TransferMode
        let resolver: ConflictResolver
        let progress: @Sendable (TransferProgress) -> Void
        let isCancelled: @Sendable () -> Bool
        var steps: [UndoStep] = []
        var fileChoice: ConflictChoice?
        var folderChoice: ConflictChoice?
        var cancelled = false
        var completed = 0
        let total: Int
        init(mode: TransferMode, resolver: ConflictResolver, total: Int,
             progress: @escaping @Sendable (TransferProgress) -> Void, isCancelled: @escaping @Sendable () -> Bool) {
            self.mode = mode; self.resolver = resolver; self.total = total
            self.progress = progress; self.isCancelled = isCancelled
        }
    }

    func std(_ url: URL) -> String { url.standardizedFileURL.resolvingSymlinksInPath().path }

    func isDirectory(_ url: URL) -> Bool {
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    /// Same location, with a trailing slash exactly when it is a folder.
    func canon(_ url: URL) -> URL {
        URL(fileURLWithPath: url.path, isDirectory: isDirectory(url))
    }

    /// Does anything (including a broken symlink) exist at `url`?
    func itemExists(_ url: URL) -> Bool {
        (try? fm.attributesOfItem(atPath: url.path)) != nil
    }

    func wrap<T>(_ url: URL, _ body: () throws -> T) throws -> T {
        do { return try body() } catch let error as FileOpError { throw error } catch {
            throw FileOpError.failed(path: url.path, reason: error.localizedDescription)
        }
    }

    /// Copies or moves `sources` into `destination`. When cancelled (resolver returns
    /// nil or `isCancelled()` turns true), stops before the next item and returns
    /// what was already done so it can still be undone.
    public func transfer(_ sources: [URL], to destination: URL, mode: TransferMode, resolver: ConflictResolver,
                         progress: @escaping @Sendable (TransferProgress) -> Void = { _ in },
                         isCancelled: @escaping @Sendable () -> Bool = { false }) async throws -> OperationRecord {
        let destPath = std(destination)
        for source in sources {
            let s = std(source)
            if isDirectory(source), destPath == s || destPath.hasPrefix(s + "/") {
                throw FileOpError.destinationInsideSource
            }
        }
        let ctx = TransferContext(mode: mode, resolver: resolver, total: sources.count, progress: progress, isCancelled: isCancelled)
        try await transferItems(sources, into: destination, ctx: ctx)
        return OperationRecord(steps: ctx.steps)
    }

    func transferItems(_ sources: [URL], into destination: URL, ctx: TransferContext) async throws {
        for source in sources {
            if ctx.cancelled || ctx.isCancelled() { ctx.cancelled = true; return }
            try await transferOne(source, into: destination, ctx: ctx)
            ctx.completed += 1
            ctx.progress(TransferProgress(completedItems: ctx.completed, totalItems: ctx.total, currentName: source.lastPathComponent))
        }
    }

    func transferOne(_ source: URL, into destination: URL, ctx: TransferContext) async throws {
        let name = source.lastPathComponent
        let sameFolder = std(source.deletingLastPathComponent()) == std(destination)
        if sameFolder {
            guard ctx.mode == .copy else { return }   // moving into its own folder does nothing
            let target = destination.appendingPathComponent(duplicateName(for: name, in: destination, fileManager: fm))
            try wrap(source) { try fm.copyItem(at: source, to: target) }
            ctx.steps.append(.created(canon(target)))
            return
        }
        var target = destination.appendingPathComponent(name)
        if itemExists(target) {
            let bothDirs = isDirectory(source) && isDirectory(target)
            let remembered = bothDirs ? ctx.folderChoice : ctx.fileChoice
            var choice: ConflictChoice
            if let remembered {
                choice = remembered
            } else {
                guard let answer = await ctx.resolver.resolve(Conflict(source: source, existing: target, bothDirectories: bothDirs)) else {
                    ctx.cancelled = true
                    return
                }
                choice = answer.choice
                if answer.applyToAll {
                    if bothDirs { ctx.folderChoice = choice } else { ctx.fileChoice = choice }
                }
            }
            if choice == .merge && !bothDirs { choice = .keepBoth }
            switch choice {
            case .skip:
                return
            case .keepBoth:
                let (base, ext) = splitName(name, isDirectory: isDirectory(source))
                target = destination.appendingPathComponent(uniqueName(base: base, ext: ext, in: destination, fileManager: fm))
            case .replace:
                let existing = target
                let trashedAt = try wrap(existing) { try trasher.trash(existing) }
                ctx.steps.append(.trashed(original: existing, trashedAt: trashedAt))
            case .merge:
                let children = try wrap(source) {
                    try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil)
                }
                try await transferItems(children, into: target, ctx: ctx)
                if ctx.mode == .move, !ctx.cancelled,
                   (try? fm.contentsOfDirectory(atPath: source.path))?.isEmpty == true {
                    let trashedAt = try wrap(source) { try trasher.trash(source) }
                    ctx.steps.append(.trashed(original: source, trashedAt: trashedAt))
                }
                return
            }
        }
        switch ctx.mode {
        case .copy:
            try wrap(source) { try fm.copyItem(at: source, to: target) }
            ctx.steps.append(.created(canon(target)))
        case .move:
            if defaultDragMode(sources: [source], destination: destination) == .move {
                try wrap(source) { try fm.moveItem(at: source, to: target) }
                ctx.steps.append(.moved(from: source, to: canon(target)))
            } else {
                // Across disks: copy, then send the original to the Trash.
                try wrap(source) { try fm.copyItem(at: source, to: target) }
                ctx.steps.append(.created(canon(target)))
                let trashedAt = try wrap(source) { try trasher.trash(source) }
                ctx.steps.append(.trashed(original: source, trashedAt: trashedAt))
            }
        }
    }

    public func trash(_ urls: [URL]) throws -> OperationRecord {
        var record = OperationRecord()
        for url in urls {
            let trashedAt = try wrap(url) { try trasher.trash(url) }
            record.steps.append(.trashed(original: url, trashedAt: trashedAt))
        }
        return record
    }

    public func rename(_ url: URL, to newName: String) throws -> (URL, OperationRecord) {
        if let problem = validateFileName(newName) { throw FileOpError.invalidName(problem) }
        let target = url.deletingLastPathComponent().appendingPathComponent(newName)
        guard target.lastPathComponent != url.lastPathComponent else { return (url, OperationRecord()) }
        let caseOnly = target.lastPathComponent.lowercased() == url.lastPathComponent.lowercased()
        if itemExists(target) && !caseOnly { throw FileOpError.nameTaken }
        try wrap(url) { try fm.moveItem(at: url, to: target) }
        return (target, OperationRecord(steps: [.renamed(from: url, to: target)]))
    }

    public func duplicate(_ urls: [URL]) throws -> ([URL], OperationRecord) {
        var created: [URL] = []
        for url in urls {
            let folder = url.deletingLastPathComponent()
            let target = folder.appendingPathComponent(duplicateName(for: url.lastPathComponent, in: folder, fileManager: fm))
            try wrap(url) { try fm.copyItem(at: url, to: target) }
            created.append(target)
        }
        return (created, OperationRecord(steps: created.map { .created(canon($0)) }))
    }

    public func createFolder(in folder: URL) throws -> (URL, OperationRecord) {
        let target = folder.appendingPathComponent(uniqueName(base: "untitled folder", ext: "", in: folder, fileManager: fm), isDirectory: true)
        try wrap(target) { try fm.createDirectory(at: target, withIntermediateDirectories: false) }
        return (target, OperationRecord(steps: [.created(target)]))
    }

    /// Adds an already-created item (e.g. a New File) to undo history.
    public static func recordCreation(_ url: URL) -> OperationRecord {
        OperationRecord(steps: [.created(url)])
    }

    /// Reverses `record` (last step first). Returns a record that redoes it.
    public func undo(_ record: OperationRecord) throws -> OperationRecord {
        var redo: [UndoStep] = []
        for step in record.steps.reversed() {
            switch step {
            case .created(let url):
                let trashedAt = try wrap(url) { try trasher.trash(url) }
                redo.append(.trashed(original: url, trashedAt: trashedAt))
            case .moved(let from, let to):
                try wrap(to) { try fm.moveItem(at: to, to: from) }
                redo.append(.moved(from: to, to: from))
            case .trashed(let original, let trashedAt):
                if itemExists(original) { throw FileOpError.nameTaken }
                try wrap(trashedAt) { try fm.moveItem(at: trashedAt, to: original) }
                redo.append(.created(original))
            case .renamed(let from, let to):
                try wrap(to) { try fm.moveItem(at: to, to: from) }
                redo.append(.renamed(from: to, to: from))
            }
        }
        return OperationRecord(steps: redo)
    }
}
