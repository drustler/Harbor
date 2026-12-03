import Foundation
import Observation

/// The servers in the sidebar: only the ones the user added, saved as a JSON list of host names.
@MainActor @Observable
public final class ServerList {
    public private(set) var hosts: [String] = []
    let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
        guard let data = try? Data(contentsOf: fileURL) else { return }
        if let decoded = try? JSONDecoder().decode([String].self, from: data) {
            hosts = decoded
        } else {
            // Never lose a file we can't read: keep it beside the new one.
            let backup = fileURL.deletingLastPathComponent().appendingPathComponent("servers.json.bak")
            try? FileManager.default.removeItem(at: backup)
            try? FileManager.default.copyItem(at: fileURL, to: backup)
        }
    }

    /// Adds `host` (an ssh host name or alias). False if it isn't a host name or is already listed.
    @discardableResult
    public func add(_ host: String) -> Bool {
        let host = host.trimmingCharacters(in: .whitespaces)
        guard RemoteLocation.isValidHost(host), !hosts.contains(host) else { return false }
        hosts.append(host)
        save()
        return true
    }

    public func remove(_ host: String) {
        hosts.removeAll { $0 == host }
        save()
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        try? encoder.encode(hosts).write(to: fileURL, options: .atomic)
    }
}
