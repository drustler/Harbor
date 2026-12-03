import Foundation
import Testing
@testable import HarborCore

@Test func photosPaneIsNoFolder() {
    let url = PhotoLibraryPane.url
    #expect(url.isPhotoLibrary && url.isVirtualPane && !url.isSearchResults && !url.isFileURL && !url.isRemote)
    #expect(SpotlightPane.recents.url.isVirtualPane && !SpotlightPane.recents.url.isPhotoLibrary)
    #expect(!URL(fileURLWithPath: "/tmp").isVirtualPane)
    #expect(breadcrumbs(for: url, home: URL(fileURLWithPath: "/Users/me")) == [Breadcrumb(title: "Photos", url: url)])
    var tab = TabState(url: url)
    tab.repairIfMissing()
    #expect(tab.url == url)
}

@Test func exportedPhotosKeepTheirNameWithoutOverwriting() throws {
    let dir = try makeTempDir()
    #expect(photoExportName("IMG_0001.HEIC", in: dir) == "IMG_0001.HEIC")
    try Data().write(to: dir.appendingPathComponent("IMG_0001.HEIC"))
    #expect(photoExportName("IMG_0001.HEIC", in: dir) == "IMG_0001 2.HEIC")
    // A name Photos gives can't escape the folder or be empty.
    #expect(photoExportName("../x/evil.jpg", in: dir) == "evil.jpg")
    #expect(photoExportName("", in: dir) == "Photo")
}
