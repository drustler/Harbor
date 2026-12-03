import AppKit
import QuickLookThumbnailing
import HarborCore
import UniformTypeIdentifiers

/// File icons (cached) and Quick Look thumbnails for the icon view.
@MainActor
enum IconCache {
    private static let cache: NSCache<NSString, NSImage> = {
        let c = NSCache<NSString, NSImage>()
        c.countLimit = 4000
        return c
    }()

    static func icon(for url: URL, isDirectory: Bool = false) -> NSImage {
        if url.isRemote { return remoteIcon(name: url.lastPathComponent, isDirectory: isDirectory) }
        let key = url.path as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(image, forKey: key)
        return image
    }

    /// Server files: an icon for the kind of file, from its extension. Never touches the disk.
    static func remoteIcon(name: String, isDirectory: Bool) -> NSImage {
        let ext = (name as NSString).pathExtension
        let key = (isDirectory ? "remote-folder" : "remote-ext:" + ext.lowercased()) as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let type: UTType = isDirectory ? .folder : (UTType(filenameExtension: ext) ?? .data)
        let image = NSWorkspace.shared.icon(for: type)
        cache.setObject(image, forKey: key)
        return image
    }

    /// A file's icon; a folder with a colored tag is tinted in that color, like Finder in macOS 26.
    static func icon(for item: FileItem) -> NSImage {
        let base = icon(for: item.url, isDirectory: item.isDirectory)
        guard item.isBrowsable, let color = item.tags.last(where: { $0.color != .none })?.color else { return base }   // the newest colored tag
        let key = "tint:\(color.rawValue):\(item.url.path)" as NSString
        if let cached = cache.object(forKey: key) { return cached }
        let tinted = tint(base, color.nsColor)
        cache.setObject(tinted, forKey: key)
        return tinted
    }

    /// Keeps the icon's shading and shape, swaps its hue for `color`.
    static func tint(_ image: NSImage, _ color: NSColor) -> NSImage {
        let size = NSSize(width: 128, height: 128)
        let out = NSImage(size: size, flipped: false) { rect in
            image.draw(in: rect)
            color.setFill()
            rect.fill(using: .color)                                  // hue and saturation from the tag
            image.draw(in: rect, from: .zero, operation: .destinationIn, fraction: 1)   // back to the icon's shape
            return true
        }
        return out
    }

    static func invalidate(_ url: URL) { cache.removeObject(forKey: url.path as NSString) }

    static func thumbnail(for url: URL, size: CGFloat) async -> NSImage? {
        guard !url.isRemote else { return nil }   // no thumbnails for server files
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size),
                                                   scale: scale, representationTypes: .thumbnail)
        return await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                continuation.resume(returning: rep?.nsImage)
            }
        }
    }
}
