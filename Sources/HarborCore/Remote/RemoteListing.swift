import Foundation
import UniformTypeIdentifiers

/// `path` as a shell word on the server (absolute, or `~`-based).
func remoteWord(_ path: String) -> String {
    if path == "~" { return "\"$HOME\"" }
    if path.hasPrefix("~/") { return "\"$HOME\"/" + shellQuote(String(path.dropFirst(2))) }
    return shellQuote(path)
}

/// `cd` into `path` on the server (absolute, or `~`-based).
func remoteCD(_ path: String) -> String {
    path.hasPrefix("~") ? "cd " + remoteWord(path) : "cd -- " + remoteWord(path)
}

/// Exit codes the listing script uses, so errors don't depend on the shell's wording.
let exitNotFound: Int32 = 73, exitNotADirectory: Int32 = 74, exitNoPermission: Int32 = 75

/// Shell script that prints the resolved folder, then five NUL-terminated fields per
/// entry: type (f d l o), size, mtime seconds, link target type (d f N, else anything), name.
/// GNU find when it has -printf, else a POSIX loop over BSD stat (macOS servers).
func listingCommand(path: String, showHidden: Bool) -> String {
    let hiddenFind = showHidden ? "" : " ! -name '.*'"
    let globs = showHidden ? "* .[!.]* ..?*" : "*"
    let d = remoteWord(path)
    return """
    [ -e \(d) ] || exit 73
    [ -d \(d) ] || exit 74
    [ -r \(d) ] && [ -x \(d) ] || exit 75
    \(remoteCD(path)) || exit 1
    printf '%s\\0' "$(pwd -P)"
    if find . -maxdepth 0 -printf '' >/dev/null 2>&1; then
      exec find . -mindepth 1 -maxdepth 1\(hiddenFind) -printf '%y\\0%s\\0%T@\\0%Y\\0%f\\0'
    fi
    set --
    for f in \(globs); do
      if [ -e "$f" ] || [ -L "$f" ]; then set -- "$@" "$f"; fi
    done
    [ $# -eq 0 ] && exit 0
    stat -f '%HT/%z/%m' -- "$@" | {
      for f in "$@"; do
        IFS= read -r line
        kind=${line%%/*}; rest=${line#*/}; size=${rest%%/*}; mtime=${rest#*/}
        case "$kind" in
          Directory) t=d ;;
          "Regular File") t=f ;;
          "Symbolic Link") t=l ;;
          *) t=o ;;
        esac
        if [ -d "$f" ]; then y=d; elif [ -e "$f" ]; then y=f; else y=N; fi
        printf '%s\\0%s\\0%s\\0%s\\0%s\\0' "$t" "$size" "$mtime" "$y" "$f"
      done
    }
    """
}

/// Parses the output of `listingCommand`.
func parseListing(_ data: Data, host: String) throws(RemoteError) -> (folder: String, items: [FileItem]) {
    var fields = data.split(separator: 0, omittingEmptySubsequences: false).map { bytes in
        String(data: Data(bytes), encoding: .utf8) ?? String(decoding: bytes, as: UTF8.self)
    }
    if fields.last == "" { fields.removeLast() }
    guard let folder = fields.first, folder.hasPrefix("/") else {
        throw .failed("The server sent an unexpected listing.")
    }
    let rest = fields.dropFirst()
    guard rest.count % 5 == 0 else { throw .failed("The server sent an unexpected listing.") }
    let base = RemoteLocation(host: host, path: folder)
    var items: [FileItem] = []
    var i = rest.startIndex
    while i < rest.endIndex {
        let type = rest[i], sizeText = rest[i + 1], mtimeText = rest[i + 2], target = rest[i + 3], name = rest[i + 4]
        i += 5
        guard !name.isEmpty, name != ".", name != ".." else { continue }
        let isLink = type == "l"
        let isDir = type == "d" || (isLink && target == "d")
        let broken = isLink && (target == "N" || target == "L")
        let mtime = Double(mtimeText).map { Date(timeIntervalSince1970: $0.rounded(.down)) }
        items.append(FileItem(url: base.appending(name).url, name: name, isDirectory: isDir, isPackage: false,
                              isHidden: name.hasPrefix("."), isSymlink: isLink, isBrokenSymlink: broken,
                              size: isDir ? nil : Int64(sizeText), modified: mtime,
                              kind: isDir ? "Folder" : remoteKind(name)))
    }
    return (folder, items)
}

/// Kind text from the file extension (no file to ask on this Mac).
func remoteKind(_ name: String) -> String {
    let ext = (name as NSString).pathExtension
    guard !ext.isEmpty, let type = UTType(filenameExtension: ext) else { return "Document" }
    return type.localizedDescription ?? "Document"
}
