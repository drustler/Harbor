import Foundation

/// The Git commands Harbor offers from the branch menu. Each one is something you asked
/// for with a click; none of them can lose work (git refuses a switch over local changes,
/// and pull only fast-forwards).
public enum GitCommand: Equatable, Sendable {
    case switchTo(String)
    case newBranch(String)
    case fetch
    case pull
    case push

    public var title: String {
        switch self {
        case .switchTo(let b): "Switching to \(b)"
        case .newBranch(let b): "Creating branch \(b)"
        case .fetch: "Fetching"
        case .pull: "Pulling"
        case .push: "Pushing"
        }
    }

    func arguments(upstream: String?) -> [String] {
        switch self {
        case .switchTo(let b): ["switch", b]
        case .newBranch(let b): ["switch", "-c", b]
        case .fetch: ["fetch", "--prune"]
        case .pull: ["pull", "--ff-only"]
        case .push: upstream == nil ? ["push", "--set-upstream", "origin", "HEAD"] : ["push"]
        }
    }

    /// Runs the command in the snapshot's repository. Git never asks for a password here:
    /// without stored credentials it fails, and the error says to log in in the terminal.
    public func run(in repo: GitSnapshot) async throws(GitError) {
        switch self {
        case .switchTo(let b), .newBranch(let b):
            guard validBranchName(b) else { throw GitError(stderr: "“\(b)” isn't a valid branch name.") }
        default: break
        }
        guard let git = gitExecutable() else { throw GitError(stderr: "Git isn't installed.") }
        let args = ["GIT_TERMINAL_PROMPT=0", git.path, "-C", repo.root.path]
            + arguments(upstream: repo.upstream)
        let result: ProcessResult
        do {
            result = try await runProcess(URL(fileURLWithPath: "/usr/bin/env"), args)
        } catch {
            throw GitError(stderr: error.message)
        }
        guard result.status == 0 else { throw GitError(stderr: result.stderr) }
    }
}

/// Local branch names, sorted.
public func gitBranches(in folder: URL) async -> [String] {
    guard let root = gitRoot(for: folder), let git = gitExecutable(),
          let r = try? await runProcess(git, ["-C", root.path, "for-each-ref", "--format=%(refname:short)", "refs/heads"]),
          r.status == 0 else { return [] }
    return String(decoding: r.stdout, as: UTF8.self).split(separator: "\n").map(String.init)
        .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
}

/// Git's rules for branch names (git check-ref-format), so nothing odd reaches the command line.
public func validBranchName(_ name: String) -> Bool {
    guard !name.isEmpty, !name.hasPrefix("-"), !name.hasPrefix("/"), !name.hasSuffix("/"), !name.hasSuffix("."),
          !name.hasSuffix(".lock"), !name.contains(".."), !name.contains("//"), !name.contains("@{"), name != "@"
    else { return false }
    let forbidden = CharacterSet(charactersIn: " ~^:?*[\\").union(.controlCharacters).union(.whitespacesAndNewlines)
    guard name.unicodeScalars.allSatisfy({ !forbidden.contains($0) }) else { return false }
    return !name.split(separator: "/").contains { $0.hasPrefix(".") }
}

/// A failed git command, explained.
public struct GitError: LocalizedError, Equatable, Sendable {
    public var errorDescription: String? { message }

    public let message: String

    public init(stderr: String) {
        let text = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.contains("would be overwritten by") {
            message = "Your changes to some files would be lost. Commit or stash them first, then try again."
        } else if text.contains("Not possible to fast-forward") || text.contains("divergent branches") {
            message = "Your branch and the remote both have new commits, so Harbor won't merge them. Merge or rebase in the terminal (F4)."
        } else if text.contains("terminal prompts disabled") || text.contains("could not read Username")
                    || text.range(of: #"Permission denied \((publickey|keyboard)"#, options: .regularExpression) != nil
                    || text.contains("Authentication failed") {
            message = "Git needs you to log in. Run the command once in the terminal (F4); after that Harbor can do it."
        } else if text.contains("rejected") && text.contains("fetch first") {
            message = "The remote has commits you don't have yet. Pull first, then push."
        } else {
            message = text.isEmpty ? "Git failed." : text
        }
    }
}
