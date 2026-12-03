import Foundation

struct ProcessResult: Sendable {
    let status: Int32
    let stdout: Data
    let stderr: String
}

/// Lets the cancellation handler stop a running child process.
final class ProcessBox: @unchecked Sendable {
    private let lock = NSLock()
    private var process: Process?
    private var cancelledFlag = false

    var cancelled: Bool { lock.withLock { cancelledFlag } }

    func set(_ p: Process) -> Bool {
        lock.withLock { process = p; return !cancelledFlag }
    }

    func cancel() {
        let p: Process? = lock.withLock { cancelledFlag = true; return process }
        guard let p, p.isRunning else { return }
        p.terminate()
        let pid = p.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 2) {
            if p.isRunning { kill(pid, SIGKILL) }
        }
    }
}

/// Splits a byte stream into lines at `\n` or `\r` (rsync redraws progress with `\r`).
final class LineSplitter: @unchecked Sendable {
    private var pending = Data()
    let onLine: @Sendable (String) -> Void
    init(_ onLine: @escaping @Sendable (String) -> Void) { self.onLine = onLine }

    func feed(_ chunk: Data) {
        pending.append(chunk)
        while let i = pending.firstIndex(where: { $0 == 0x0A || $0 == 0x0D }) {
            let line = pending[pending.startIndex..<i]
            pending = Data(pending[pending.index(after: i)...])
            if !line.isEmpty { onLine(String(decoding: line, as: UTF8.self)) }
        }
    }

    func finish() {
        if !pending.isEmpty { onLine(String(decoding: pending, as: UTF8.self)) }
        pending = Data()
    }
}

/// Runs a child process off the main thread. Cancelling the calling task stops it
/// (SIGTERM, then SIGKILL after 2 s) and throws `.cancelled`.
func runProcess(_ executable: URL, _ args: [String],
                onLine: (@Sendable (String) -> Void)? = nil) async throws(RemoteError) -> ProcessResult {
    let box = ProcessBox()
    do {
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<ProcessResult, Error>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    let process = Process()
                    process.executableURL = executable
                    process.arguments = args
                    process.standardInput = FileHandle.nullDevice
                    let out = Pipe(), err = Pipe()
                    process.standardOutput = out
                    process.standardError = err
                    guard box.set(process) else { cont.resume(throwing: RemoteError.cancelled); return }
                    do { try process.run() } catch {
                        cont.resume(throwing: RemoteError.failed("Couldn't start \(executable.lastPathComponent): \(error.localizedDescription)"))
                        return
                    }
                    if box.cancelled { box.cancel() }
                    var errData = Data()
                    let group = DispatchGroup()
                    group.enter()
                    DispatchQueue.global().async {
                        errData = err.fileHandleForReading.readDataToEndOfFile()
                        group.leave()
                    }
                    let splitter = onLine.map(LineSplitter.init)
                    var outData = Data()
                    while true {
                        let chunk = out.fileHandleForReading.availableData
                        if chunk.isEmpty { break }
                        outData.append(chunk)
                        splitter?.feed(chunk)
                    }
                    splitter?.finish()
                    process.waitUntilExit()
                    group.wait()
                    if box.cancelled { cont.resume(throwing: RemoteError.cancelled); return }
                    cont.resume(returning: ProcessResult(status: process.terminationStatus, stdout: outData,
                                                         stderr: String(decoding: errData, as: UTF8.self)))
                }
            }
        } onCancel: {
            box.cancel()
        }
    } catch let e as RemoteError {
        throw e
    } catch {
        throw .failed(error.localizedDescription)
    }
}
