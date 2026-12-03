import Foundation

public struct FileTemplate: Equatable, Identifiable, Sendable {
    public let id: String
    public let displayName: String
    public let fileExtension: String
    /// File whose contents are copied; nil means an empty file.
    public let sourceURL: URL?

    public static let plainText = FileTemplate(id: "plain-text", displayName: "Plain Text", fileExtension: "txt", sourceURL: nil)
    public static let markdown = FileTemplate(id: "markdown", displayName: "Markdown", fileExtension: "md", sourceURL: nil)
    public static let empty = FileTemplate(id: "empty", displayName: "Empty File", fileExtension: "", sourceURL: nil)
}

/// Built-in New File types plus every file in the user's templates folder.
public struct TemplateLibrary: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    public func templates() -> [FileTemplate] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let user = names
            .filter { !$0.hasPrefix(".") }
            .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            .compactMap { name -> FileTemplate? in
                let url = folder.appendingPathComponent(name)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), !isDir.boolValue else { return nil }
                let (base, ext) = splitName(name, isDirectory: false)
                return FileTemplate(id: "user:\(name)", displayName: base, fileExtension: ext, sourceURL: url)
            }
        return [.plainText, .markdown, .empty] + user
    }

    public func createFile(from template: FileTemplate, in folder: URL) throws -> URL {
        let name = uniqueName(base: "untitled", ext: template.fileExtension, in: folder)
        let target = folder.appendingPathComponent(name)
        if let source = template.sourceURL {
            try FileManager.default.copyItem(at: source, to: target)
        } else {
            try Data().write(to: target, options: .withoutOverwriting)
        }
        return target
    }
}
