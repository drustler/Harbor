import Foundation
import Testing
@testable import HarborCore

@Test func parsesTypedRemotePaths() {
    #expect(RemoteLocation.parse("example-host:/data/runs") == RemoteLocation(host: "example-host", path: "/data/runs"))
    #expect(RemoteLocation.parse("example-host:/data/runs/") == RemoteLocation(host: "example-host", path: "/data/runs"))
    #expect(RemoteLocation.parse(" example-host:/data/../x ") == RemoteLocation(host: "example-host", path: "/x"))
    #expect(RemoteLocation.parse("example-host:~/runs") == RemoteLocation(host: "example-host", path: "~/runs"))
    #expect(RemoteLocation.parse("example-host:~") == RemoteLocation(host: "example-host", path: "~"))
    #expect(RemoteLocation.parse("example-host:") == RemoteLocation(host: "example-host", path: "~"))
    #expect(RemoteLocation.parse("me@example-host:/x")?.host == "me@example-host")
    #expect(RemoteLocation.parse("ssh://example-host/data/a%20b")?.path == "/data/a b")
    #expect(RemoteLocation.parse("/Users/me") == nil)
    #expect(RemoteLocation.parse("~/Documents") == nil)
    #expect(RemoteLocation.parse("C:\\Users") == nil)
    #expect(RemoteLocation.parse("example-host:relative/x") == nil)
    #expect(RemoteLocation.parse("") == nil)
}

@Test func urlRoundTripKeepsOddNames() {
    let loc = RemoteLocation(host: "example-host", path: "/r/it's #1 ü% ?x")
    #expect(RemoteLocation(url: loc.url) == loc)
    #expect(loc.url.isRemote)
    #expect(!URL(fileURLWithPath: "/tmp").isRemote)
    #expect(loc.display == "example-host:/r/it's #1 ü% ?x")
    #expect(loc.name == "it's #1 ü% ?x")
    #expect(loc.parent == RemoteLocation(host: "example-host", path: "/r"))
    #expect(RemoteLocation(host: "h1", path: "/").parent == nil)
    #expect(RemoteLocation(host: "h1", path: "/").name == "h1")
    #expect(RemoteLocation(host: "h1", path: "/a").appending("b c") == RemoteLocation(host: "h1", path: "/a/b c"))
    #expect(RemoteLocation(host: "h1", path: "/").appending("b") == RemoteLocation(host: "h1", path: "/b"))
    let home = RemoteLocation(host: "me@h1", path: "~/x")
    #expect(RemoteLocation(url: home.url) == home)
    #expect(RemoteLocation(url: RemoteLocation(host: "h1", path: "~").url) == RemoteLocation(host: "h1", path: "~"))
}

@Test func shellQuoteEscapesSingleQuotes() {
    #expect(shellQuote("a b") == "'a b'")
    #expect(shellQuote("it's") == "'it'\\''s'")
    #expect(shellQuote("-rf") == "'-rf'")
}

@Test func pathInputResolvesRemote() {
    #expect(PathInput().resolve("example-host:/x", relativeTo: URL(fileURLWithPath: "/")) ==
            .remote(RemoteLocation(host: "example-host", path: "/x")))
}

@Test func copyPathForRemoteIsHostColonPath() {
    let url = RemoteLocation(host: "example-host", path: "/a b").url
    let home = URL(fileURLWithPath: "/Users/x")
    #expect(formatPaths([url], as: .absolute, home: home) == "example-host:/a b")
    #expect(formatPaths([url], as: .tilde, home: home) == "example-host:/a b")
    #expect(formatPaths([url], as: .shellQuoted, home: home) == "'example-host:/a b'")
}

@Test func remoteBreadcrumbsStartAtHost() {
    let url = RemoteLocation(host: "example-host", path: "/srv/runs").url
    let crumbs = breadcrumbs(for: url, home: URL(fileURLWithPath: "/Users/x"))
    #expect(crumbs.map(\.title) == ["example-host", "srv", "runs"])
    #expect(crumbs.map { RemoteLocation(url: $0.url)?.path } == ["/", "/srv", "/srv/runs"])
}

@Test func replaceURLKeepsHistory() {
    var tab = TabState(url: URL(fileURLWithPath: "/a"))
    tab.navigate(to: RemoteLocation(host: "h1", path: "~").url)
    tab.replaceURL(RemoteLocation(host: "h1", path: "/home/me").url)
    #expect(tab.url == RemoteLocation(host: "h1", path: "/home/me").url)
    let back = tab.goBack()
    #expect(back && tab.url.path == "/a")
    let forward = tab.goForward()
    #expect(forward)
    #expect(RemoteLocation(url: tab.url)?.path == "/home/me")
}

@Test func remoteTabIsNotRepairedAsMissing() {
    var tab = TabState(url: RemoteLocation(host: "h1", path: "/nope").url)
    tab.repairIfMissing()
    #expect(tab.url.isRemote)
}

@Test func serverPathsAreNotCheckedAgainstThisMac() {
    // /private/tmp exists on this Mac, so NSString.standardizingPath would drop "/private".
    #expect(RemoteLocation.parse("example-host:/private/tmp/x")?.path == "/private/tmp/x")
    #expect(RemoteLocation.parse("example-host:/a/./b/../c//d/")?.path == "/a/c/d")
    #expect(RemoteLocation.parse("example-host:/..")?.path == "/")
    #expect(RemoteLocation.parse("example-host:~/a/../b")?.path == "~/b")
    #expect(RemoteLocation(url: RemoteLocation(host: "h1", path: "/private/var").url)?.path == "/private/var")
}

@Test func badSSHLinksAreRejected() {
    #expect(RemoteLocation(url: URL(string: "ssh://-oProxyCommand=cmd/tmp")!) == nil)
    #expect(RemoteLocation.parse("ssh://a%20b/x") == nil)
    #expect(RemoteLocation.parse("ssh://x/tmp") == nil)   // one letter, like a drive
    #expect(RemoteLocation.parse("ssh://me@example-host/tmp") == RemoteLocation(host: "me@example-host", path: "/tmp"))
}
