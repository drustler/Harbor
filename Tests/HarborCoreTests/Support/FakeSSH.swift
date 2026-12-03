import Foundation
@testable import HarborCore

/// An `ssh` stand-in that runs the remote command on this Mac, so listing and rsync
/// can be tested without a server. `prefix` is shell code run before the command.
func makeFakeSSH(prefix: String = "") throws -> URL {
    let dir = try makeTempDir()
    let url = dir.appendingPathComponent("ssh")
    let script = """
    #!/bin/sh
    for a in "$@"; do [ "$a" = "-G" ] && { echo "user tester"; echo "controlpath none"; exit 0; }; done
    for a in "$@"; do [ "$a" = "-O" ] && exit 0; done
    while [ $# -gt 0 ]; do
      case "$1" in
        -o|-p|-l|-i|-F|-J) shift 2 ;;
        -*) shift ;;
        *) break ;;
      esac
    done
    shift  # host
    \(prefix)
    exec /bin/sh -c "$*"
    """
    try script.write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}

func makeScript(in dir: URL, name: String, body: String) throws -> URL {
    let url = dir.appendingPathComponent(name)
    try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
    return url
}

/// Creates `files` (relative path → contents) under `root`, making folders as needed.
func makeTree(at root: URL, files: [String: String]) throws {
    for (rel, text) in files {
        let url = root.appendingPathComponent(rel)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }
    if files.isEmpty { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
}
