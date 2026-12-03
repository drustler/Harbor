import Foundation

/// One reversible change made by a file operation.
public enum UndoStep: Sendable, Equatable {
    case created(URL)
    case moved(from: URL, to: URL)
    case trashed(original: URL, trashedAt: URL)
    case renamed(from: URL, to: URL)
    /// Finder tags changed on an item.
    case tagged(URL, before: [FileTag], after: [FileTag])
}

/// Everything one operation did, in order, so it can be undone.
public struct OperationRecord: Sendable, Equatable {
    public var steps: [UndoStep]
    public init(steps: [UndoStep] = []) { self.steps = steps }
    public var isEmpty: Bool { steps.isEmpty }
}

public enum TransferMode: Sendable { case copy, move }

public enum ConflictChoice: Sendable, Equatable { case replace, keepBoth, skip, merge }

public struct Conflict: Sendable, Equatable {
    public let source: URL
    public let existing: URL
    public let bothDirectories: Bool

    public init(source: URL, existing: URL, bothDirectories: Bool) {
        self.source = source
        self.existing = existing
        self.bothDirectories = bothDirectories
    }
}

public protocol ConflictResolver: Sendable {
    /// nil cancels the whole operation.
    func resolve(_ conflict: Conflict) async -> (choice: ConflictChoice, applyToAll: Bool)?
}

public struct TransferProgress: Sendable {
    public let completedItems: Int
    public let totalItems: Int
    public let currentName: String
}

public enum FileOpError: Error, Equatable, Sendable {
    case invalidName(FileNameProblem)
    case nameTaken
    case destinationInsideSource
    /// Replace would trash the item being copied/moved, or a folder that contains it.
    case cannotReplaceSource
    case failed(path: String, reason: String)

    public var message: String {
        switch self {
        case .invalidName(let problem): problem.message
        case .nameTaken: "An item with that name already exists."
        case .destinationInsideSource: "A folder can't be copied or moved into itself."
        case .cannotReplaceSource: "That item can't be replaced because it contains what you're copying or moving."
        case .failed(let path, let reason): "“\((path as NSString).lastPathComponent)”: \(reason)"
        }
    }
}

/// Move when source and destination are on the same disk, copy otherwise (like Finder).
public func defaultDragMode(sources: [URL], destination: URL) -> TransferMode {
    func volume(_ url: URL) -> String? {
        (try? url.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier).map { "\($0)" }
    }
    guard let dest = volume(destination) else { return .copy }
    return sources.allSatisfy { volume($0) == dest } ? .move : .copy
}

/// An operation failed after doing part of its work. `completed` holds what was done,
/// so it can still be undone.
public struct PartialOperationError: Error, Sendable {
    public let underlying: FileOpError
    public let completed: OperationRecord
    public init(underlying: FileOpError, completed: OperationRecord) {
        self.underlying = underlying; self.completed = completed
    }
    public var message: String { underlying.message }
}
