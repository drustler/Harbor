import Foundation

/// Host aliases from `~/.ssh/config`, in file order, without wildcard patterns.
/// `Include` is not followed in v1.
public func sshHosts(inConfig text: String) -> [String] {
    var hosts: [String] = []
    for rawLine in text.split(whereSeparator: \.isNewline) {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        guard !line.hasPrefix("#") else { continue }
        // "Host a b" or "Host=a b"
        let parts = line.split(maxSplits: 1, whereSeparator: { $0 == " " || $0 == "\t" || $0 == "=" })
        guard parts.count == 2, parts[0].lowercased() == "host" else { continue }
        // Several names on one Host line are one server (e.g. a short name and its address): list the first.
        let names = parts[1].split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        if let alias = names.first(where: { !$0.contains("*") && !$0.contains("?") && !$0.hasPrefix("!") }),
           !hosts.contains(alias) {
            hosts.append(alias)
        }
    }
    return hosts
}

/// From `ssh -G host` output: does the user's config already share connections?
public func hasOwnControlPath(sshG output: String) -> Bool {
    for line in output.split(whereSeparator: \.isNewline) {
        let parts = line.split(separator: " ", maxSplits: 1)
        if parts.count == 2, parts[0].lowercased() == "controlpath" {
            return parts[1].trimmingCharacters(in: .whitespaces).lowercased() != "none"
        }
    }
    return false
}

/// `-o` options for every ssh call. Never prompts, never hangs on a dead link,
/// and shares one connection when the user's config doesn't already.
public func sshOptions(ownControlPath: Bool, cacheFolder: URL, batch: Bool = true) -> [String] {
    var opts = batch ? ["-o", "BatchMode=yes"] : []
    opts += ["-o", "ConnectTimeout=10", "-o", "ServerAliveInterval=15"]
    if !ownControlPath {
        opts += ["-o", "ControlMaster=auto", "-o", "ControlPath=\(cacheFolder.path)/cm-%C", "-o", "ControlPersist=10m"]
    }
    return opts
}

public enum RemoteError: Error, Equatable, Sendable {
    case authRequired
    case hostUnknown(String)
    case unreachable(String)
    case notFound, permissionDenied, notADirectory
    case noRsyncOnServer, noLocalRsync
    case cancelled
    case failed(String)

    public var message: String {
        switch self {
        case .authRequired: "This server needs you to log in."
        case .hostUnknown(let h): "Harbor can't find a server called “\(h)”."
        case .unreachable(let h): "Harbor can't reach “\(h)”. Check the connection and try again."
        case .notFound: "This folder doesn't exist on the server."
        case .permissionDenied: "You don't have permission to read this folder on the server."
        case .notADirectory: "This is a file on the server, not a folder."
        case .noRsyncOnServer: "The server has no rsync, so Harbor can't download from it."
        case .noLocalRsync: "Downloading needs rsync 3: brew install rsync"
        case .cancelled: "Cancelled."
        case .failed(let why): why.isEmpty ? "Something went wrong talking to the server." : why
        }
    }
}

/// Turns a failed ssh call (exit status + stderr) into something to show.
public func classifySSHFailure(status: Int32, stderr: String) -> RemoteError {
    let lines = stderr.split(whereSeparator: \.isNewline).map(String.init)
    if status == 255 {
        // ssh says "Permission denied (publickey,…)"; rsync's file errors say "Permission denied (13)".
        let authDenied = stderr.range(of: #"Permission denied \([a-z]"#, options: .regularExpression) != nil
        if authDenied || stderr.contains("Host key verification failed") {
            return .authRequired
        }
        if let line = lines.first(where: { $0.contains("Could not resolve hostname") }),
           let r = line.range(of: "Could not resolve hostname ") {
            let rest = line[r.upperBound...]
            return .hostUnknown(String(rest.prefix { $0 != ":" }))
        }
        if let line = lines.first(where: { $0.contains("connect to host ") }),
           let r = line.range(of: "connect to host ") {
            return .unreachable(String(line[r.upperBound...].prefix { $0 != " " }))
        }
        if stderr.contains("Connection refused") || stderr.contains("timed out") || stderr.contains("Connection closed") {
            return .unreachable("")
        }
    }
    switch status {   // the listing script's own checks
    case exitNotFound: return .notFound
    case exitNotADirectory: return .notADirectory
    case exitNoPermission: return .permissionDenied
    default: break
    }
    if status == 127 && stderr.contains("rsync") { return .noRsyncOnServer }
    if stderr.contains("No such file or directory") { return .notFound }
    if stderr.contains("Not a directory") { return .notADirectory }
    if stderr.contains("Permission denied") { return .permissionDenied }
    return .failed(lines.last ?? "")
}
