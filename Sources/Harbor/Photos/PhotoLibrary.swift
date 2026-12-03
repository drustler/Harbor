import AppKit
import HarborCore
import Observation
import Photos
import UniformTypeIdentifiers

/// The user's Photos library through PhotoKit: every photo and video, iCloud ones included.
/// Harbor only reads it; exporting writes copies, the library itself never changes.
@MainActor @Observable
final class PhotoLibrary: NSObject, PHPhotoLibraryChangeObserver {
    static let shared = PhotoLibrary()

    private(set) var status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
    private(set) var count = 0
    @ObservationIgnored private var fetch: PHFetchResult<PHAsset>?
    @ObservationIgnored private let images = PHCachingImageManager()
    @ObservationIgnored private var observing = false

    var isAllowed: Bool { status == .authorized || status == .limited }

    func asset(at index: Int) -> PHAsset? {
        guard let fetch, index >= 0, index < fetch.count else { return nil }
        return fetch.object(at: index)
    }

    /// Shows the system's "Harbor would like to access your photos" once; afterwards loads.
    func requestAccess() {
        PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
            Task { @MainActor in
                self.status = status
                self.loadIfAllowed()
            }
        }
    }

    /// Newest first, like Photos' library view.
    func loadIfAllowed() {
        status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard isAllowed else { return }
        if !observing {
            PHPhotoLibrary.shared().register(self)
            observing = true
        }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        fetch = PHAsset.fetchAssets(with: options)
        count = fetch?.count ?? 0
    }

    nonisolated func photoLibraryDidChange(_ change: PHChange) {
        Task { @MainActor in
            guard let fetch = self.fetch, let details = change.changeDetails(for: fetch) else { return }
            self.fetch = details.fetchResultAfterChanges
            self.count = details.fetchResultAfterChanges.count
        }
    }

    /// A thumbnail at `side` points (iCloud-only photos are fetched as needed).
    func thumbnail(for asset: PHAsset, side: Double) async -> NSImage? {
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let size = CGSize(width: side * scale, height: side * scale)
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        return await withCheckedContinuation { continuation in
            images.requestImage(for: asset, targetSize: size, contentMode: .aspectFit, options: options) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }

    // MARK: Export

    /// The file behind an asset: the edited version if there is one, else the original.
    static func primaryResource(of asset: PHAsset) -> (resource: PHAssetResource, name: String)? {
        let resources = PHAssetResource.assetResources(for: asset)
        let preferred: [PHAssetResourceType] = asset.mediaType == .video ? [.fullSizeVideo, .video] : [.fullSizePhoto, .photo]
        guard let resource = preferred.lazy.compactMap({ type in resources.first { $0.type == type } }).first ?? resources.first
        else { return nil }
        // Edited versions are called "FullSizeRender"; keep the original's name with the edit's type.
        let original = resources.first { $0.type == .photo || $0.type == .video }?.originalFilename ?? resource.originalFilename
        let ext = (resource.originalFilename as NSString).pathExtension
        let base = (original as NSString).deletingPathExtension
        return (resource, ext.isEmpty ? original : base + "." + ext)
    }

    static func suggestedName(for asset: PHAsset) -> String {
        primaryResource(of: asset)?.name ?? "Photo"
    }

    /// Writes copies of `assets` into `folder` (downloading from iCloud when needed).
    /// Existing files are never overwritten. Returns the new files.
    func export(_ assets: [PHAsset], to folder: URL) async throws -> [URL] {
        var written: [URL] = []
        for asset in assets {
            guard let (resource, name) = Self.primaryResource(of: asset) else { continue }
            let target = folder.appendingPathComponent(photoExportName(name, in: folder))
            let options = PHAssetResourceRequestOptions()
            options.isNetworkAccessAllowed = true
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                PHAssetResourceManager.default().writeData(for: resource, toFile: target, options: options) { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            }
            written.append(target)
        }
        return written
    }

    /// A fresh folder for copies that are opened, copied or dragged out.
    static func temporaryFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Harbor Photos", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Drag a photo out: Finder (or any app) receives the file once it is exported.
    static func dragProvider(for asset: PHAsset) -> NSItemProvider {
        let provider = NSItemProvider()
        let name = suggestedName(for: asset)
        let type = UTType(filenameExtension: (name as NSString).pathExtension) ?? (asset.mediaType == .video ? .movie : .image)
        provider.suggestedName = name
        provider.registerFileRepresentation(forTypeIdentifier: type.identifier, fileOptions: [], visibility: .all) { done in
            Task { @MainActor in
                do {
                    let urls = try await PhotoLibrary.shared.export([asset], to: try temporaryFolder())
                    done(urls.first, false, urls.first == nil ? CocoaError(.fileNoSuchFile) : nil)
                } catch {
                    done(nil, false, error)
                }
            }
            return nil
        }
        return provider
    }
}
