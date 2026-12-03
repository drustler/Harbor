import CoreServices
import Foundation

/// Calls `onChange` when the folder's own entries change, or the folder itself is
/// removed or renamed. Callbacks arrive on a background queue.
public final class DirectoryWatcher: @unchecked Sendable {
    let url: URL
    let onChange: @Sendable () -> Void
    private var stream: FSEventStreamRef?
    private let queue = DispatchQueue(label: "harbor.watcher")

    public init(url: URL, onChange: @escaping @Sendable () -> Void) {
        self.url = url
        self.onChange = onChange
    }

    deinit { stop() }

    /// What the C callback sees. Retained by the stream itself, so a callback
    /// still in flight while the watcher goes away can't touch freed memory.
    final class Box {
        let path: String
        let onChange: @Sendable () -> Void
        init(path: String, onChange: @escaping @Sendable () -> Void) { self.path = path; self.onChange = onChange }

        /// Only changes to the folder's own entries matter: FSEvents also reports
        /// everything deeper down (e.g. caches under ~/Library), which would reload constantly.
        func handle(paths: [String], flags: [FSEventStreamEventFlags]) {
            let rescan = UInt32(kFSEventStreamEventFlagMustScanSubDirs | kFSEventStreamEventFlagRootChanged
                                | kFSEventStreamEventFlagUnmount | kFSEventStreamEventFlagKernelDropped
                                | kFSEventStreamEventFlagUserDropped)
            for (p, f) in zip(paths, flags) {
                let trimmed = p.count > 1 && p.hasSuffix("/") ? String(p.dropLast()) : p
                if trimmed == path || f & rescan != 0 { onChange(); return }
            }
        }
    }

    public func start() {
        guard stream == nil else { return }
        // FSEvents reports real paths (/private/tmp, not /tmp).
        // (Foundation's resolvingSymlinksInPath strips /private, so use realpath.)
        let real = url.withUnsafeFileSystemRepresentation { rep -> String? in
            guard let rep, let r = realpath(rep, nil) else { return nil }
            defer { free(r) }
            return String(cString: r)
        } ?? url.standardizedFileURL.path
        let box = Box(path: real, onChange: onChange)
        var context = FSEventStreamContext(
            version: 0, info: Unmanaged.passUnretained(box).toOpaque(),
            retain: { info in
                guard let info else { return nil }
                _ = Unmanaged<Box>.fromOpaque(info).retain()
                return info
            },
            release: { info in
                guard let info else { return }
                Unmanaged<Box>.fromOpaque(info).release()
            },
            copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, flags, _ in
            guard let info else { return }
            let list = (Unmanaged<CFArray>.fromOpaque(paths).takeUnretainedValue() as? [String]) ?? []
            let flagList = Array(UnsafeBufferPointer(start: flags, count: count))
            Unmanaged<Box>.fromOpaque(info).takeUnretainedValue().handle(paths: list, flags: flagList)
        }
        let flags = UInt32(kFSEventStreamCreateFlagWatchRoot | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagUseCFTypes)
        guard let s = FSEventStreamCreate(nil, callback, &context, [url.path] as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.1, flags) else { return }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }

    public func stop() {
        guard let s = stream else { return }
        FSEventStreamStop(s)
        FSEventStreamInvalidate(s)
        FSEventStreamRelease(s)
        stream = nil
    }
}
