import Foundation

/// The sidebar's iCloud Photos: the user's Photos library shown in a pane (not a folder).
public enum PhotoLibraryPane {
    static let scheme = "harbor-photos"
    public static let url = URL(string: "\(scheme)://library")!
    public static let title = "Photos"
}

public extension URL {
    /// The Photos library pane.
    var isPhotoLibrary: Bool { scheme == PhotoLibraryPane.scheme }
    /// Recents, a tag or Photos: a pane that isn't a folder. Nothing can be created,
    /// pasted or dropped "here", there is no enclosing folder, and nothing is watched.
    var isVirtualPane: Bool { isSearchResults || isPhotoLibrary }
}

/// The file name for a photo exported into `folder`: the name Photos keeps for it,
/// made unique so nothing is overwritten.
public func photoExportName(_ original: String, in folder: URL) -> String {
    var name = (original as NSString).lastPathComponent
    if name.isEmpty || name == "." || name == ".." { name = "Photo" }
    let (base, ext) = splitName(name, isDirectory: false)
    return uniqueName(base: base, ext: ext, in: folder)
}
