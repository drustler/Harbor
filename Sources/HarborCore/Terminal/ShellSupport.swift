import Darwin
import Foundation

/// The current folder of process `pid` (a shell Harbor started), or nil if it's gone.
public func processWorkingDirectory(pid: pid_t) -> String? {
    var info = proc_vnodepathinfo()
    let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
    guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
    return withUnsafeBytes(of: info.pvi_cdir.vip_path) { raw in
        String(cString: raw.bindMemory(to: CChar.self).baseAddress!)
    }
}

/// The path with symlinks resolved the way the kernel reports it (/tmp → /private/tmp).
/// Foundation's resolvingSymlinksInPath strips /private, so this uses realpath(3).
public func realPath(_ url: URL) -> String {
    url.withUnsafeFileSystemRepresentation { rep -> String? in
        guard let rep, let r = realpath(rep, nil) else { return nil }
        defer { free(r) }
        return String(cString: r)
    } ?? url.standardizedFileURL.path
}

/// Typed into an idle shell to follow the file view: Ctrl-U clears anything half-typed,
/// the leading space keeps it out of history (with HIST_IGNORE_SPACE).
/// Folders under `home` use a short `~/…` form.
public func shellCDCommand(to url: URL, home: URL) -> String {
    func quote(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    let path = url.standardizedFileURL.path
    let homePath = home.standardizedFileURL.path
    if path == homePath { return "\u{15} cd ~\r" }
    if path.hasPrefix(homePath + "/") {
        return "\u{15} cd ~/\(quote(String(path.dropFirst(homePath.count + 1))))\r"
    }
    return "\u{15} cd -- \(quote(path))\r"
}

/// The user's login shell from the user database, falling back to zsh.
public func loginShell() -> String {
    if let pw = getpwuid(getuid()), let shell = pw.pointee.pw_shell {
        let path = String(cString: shell)
        if FileManager.default.isExecutableFile(atPath: path) { return path }
    }
    return "/bin/zsh"
}
