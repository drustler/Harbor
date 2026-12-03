import Foundation

public enum FileNameProblem: Equatable, Sendable {
    case empty, containsSlash, reserved, tooLong

    public var message: String {
        switch self {
        case .empty: "A name can't be empty."
        case .containsSlash: "A name can't contain “/”."
        case .reserved: "“.” and “..” are reserved names."
        case .tooLong: "That name is too long (255 bytes at most)."
        }
    }
}

public func validateFileName(_ name: String) -> FileNameProblem? {
    if name.trimmingCharacters(in: .whitespaces).isEmpty { return .empty }
    if name.contains("/") { return .containsSlash }
    if name == "." || name == ".." { return .reserved }
    if name.utf8.count > 255 { return .tooLong }
    return nil
}

func joinName(_ base: String, _ ext: String) -> String {
    ext.isEmpty ? base : base + "." + ext
}

/// `untitled.md`, then `untitled 2.md`, `untitled 3.md`…
public func uniqueName(base: String, ext: String, in folder: URL, fileManager: FileManager = .default) -> String {
    func exists(_ name: String) -> Bool {
        fileManager.fileExists(atPath: folder.appendingPathComponent(name).path)
    }
    var candidate = joinName(base, ext)
    var n = 2
    while exists(candidate) {
        candidate = joinName("\(base) \(n)", ext)
        n += 1
    }
    return candidate
}

/// Splits a name into base and extension, treating folders and dotfiles as having none.
func splitName(_ name: String, isDirectory: Bool) -> (base: String, ext: String) {
    let ns = name as NSString
    let ext = ns.pathExtension
    if isDirectory || ext.isEmpty || ns.deletingPathExtension.isEmpty { return (name, "") }
    return (ns.deletingPathExtension, ext)
}

/// `report.pdf` → `report copy.pdf`, then `report copy 2.pdf`.
public func duplicateName(for name: String, in folder: URL, fileManager: FileManager = .default) -> String {
    var isDir: ObjCBool = false
    fileManager.fileExists(atPath: folder.appendingPathComponent(name).path, isDirectory: &isDir)
    let (base, ext) = splitName(name, isDirectory: isDir.boolValue)
    return uniqueName(base: base + " copy", ext: ext, in: folder, fileManager: fileManager)
}
