import Foundation

/// Talks to servers with the system ssh and rsync. Read-only on the server.
public actor RemoteClient {
    let ssh: URL
    public private(set) var rsync: URL?
    let cacheFolder: URL
    private var ownControlPath: [String: Bool] = [:]

    public init(ssh: URL = URL(fileURLWithPath: "/usr/bin/ssh"), rsync: URL? = nil, cacheFolder: URL) {
        self.ssh = ssh
        self.rsync = rsync
        self.cacheFolder = cacheFolder
    }

    public func setRsync(_ url: URL?) { rsync = url }

    /// The ssh options for `host` (asks `ssh -G` once per host).
    func sshArgs(for host: String, batch: Bool = true) async -> [String] {
        let own: Bool
        if let known = ownControlPath[host] {
            own = known
        } else {
            let result = try? await runProcess(ssh, ["-G", "--", host])
            own = result.map { hasOwnControlPath(sshG: String(decoding: $0.stdout, as: UTF8.self)) } ?? false
            ownControlPath[host] = own
        }
        return sshOptions(ownControlPath: own, cacheFolder: cacheFolder, batch: batch)
    }

    /// Full argument list for `ssh` to run `script` with the server's /bin/sh
    /// (the login shell may not be POSIX, e.g. fish).
    func sshCommand(_ host: String, _ script: String, batch: Bool = true) async -> [String] {
        await sshArgs(for: host, batch: batch) + ["--", host, "sh -c " + shellQuote(script)]
    }

    /// Lists a server folder. `~` locations come back resolved to absolute paths.
    public func list(_ loc: RemoteLocation, showHidden: Bool) async throws(RemoteError) -> (resolved: RemoteLocation, items: [FileItem]) {
        let args = await sshCommand(loc.host, listingCommand(path: loc.path, showHidden: showHidden))
        let result = try await runProcess(ssh, args)
        guard result.status == 0 else { throw classifySSHFailure(status: result.status, stderr: result.stderr) }
        let (folder, items) = try parseListing(result.stdout, host: loc.host)
        return (RemoteLocation(host: loc.host, path: folder), items)
    }

    /// `ssh` command for the user to log in interactively (password, 2FA, host key).
    /// It leaves a shared connection open for 10 minutes that Harbor then reuses.
    public func loginArguments(host: String) async -> [String] {
        let opts = await sshArgs(for: host, batch: false)
        let extra = opts.contains("ControlMaster=auto") ? [] : ["-o", "ControlMaster=auto", "-o", "ControlPersist=10m"]
        return [ssh.path] + opts + extra + ["--", host, "true"]
    }

    /// Is a shared connection to `host` up (after logging in)?
    public func isConnected(host: String) async -> Bool {
        let result = try? await runProcess(ssh, await sshArgs(for: host) + ["-O", "check", "--", host])
        return result?.status == 0
    }

    public func isDirectory(_ loc: RemoteLocation) async throws(RemoteError) -> Bool {
        let script = "if [ -d \(loc.path.hasPrefix("~") ? "\"$HOME\"" + shellQuote(String(loc.path.dropFirst())) : shellQuote(loc.path)) ]; then echo d; else echo f; fi"
        let result = try await runProcess(ssh, await sshCommand(loc.host, script))
        guard result.status == 0 else { throw classifySSHFailure(status: result.status, stderr: result.stderr) }
        return String(decoding: result.stdout, as: UTF8.self).hasPrefix("d")
    }
}
