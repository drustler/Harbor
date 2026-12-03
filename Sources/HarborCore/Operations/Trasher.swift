import Foundation

/// Moves items to the Trash. Harbor never deletes user files outright.
public protocol Trasher: Sendable {
    /// Returns where the item now lives in the Trash.
    func trash(_ url: URL) throws -> URL
}

public struct SystemTrasher: Trasher {
    public init() {}
    public func trash(_ url: URL) throws -> URL {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        guard let result = resulting as URL? else {
            throw FileOpError.failed(path: url.path, reason: "The Trash didn't report where the item went.")
        }
        return result
    }
}
