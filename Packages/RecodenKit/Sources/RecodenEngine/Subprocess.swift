import Darwin
import Foundation
import RecodenCore

public struct ProcessResult: Sendable {
    public let status: Int32
    public let output: String
    public let error: String
}

/// Runs programs with an argument array. Nothing in Recoden goes through a shell.
public enum Subprocess {
    /// What child processes see: an app gets no Homebrew in its PATH, and loader overrides are left out.
    public static let environment: [String: String] = {
        var result = ProcessInfo.processInfo.environment.filter { !$0.key.lowercased().hasPrefix("dyld_") && !$0.key.hasPrefix("AV_LOG") && $0.key != "FFREPORT" }
        let path = (result["PATH"] ?? "").split(separator: ":").map(String.init)
        result["PATH"] = (path + ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin", "/usr/sbin", "/sbin"]).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }.joined(separator: ":")
        return result
    }()

    public static func run(_ path: String, _ arguments: [String], folder: URL? = nil, timeout: TimeInterval = 60) async throws -> ProcessResult {
        let output = LineBuffer(), error = LineBuffer()
        let process = RunningProcess(path: path, arguments: arguments, folder: folder, onOutput: { output.append($0) }, onError: { error.append($0) })
        return try await withTaskCancellationHandler {
            try process.start()
            let watchdog = Task { try await Task.sleep(for: .seconds(timeout)); process.stop() }
            let status = await process.waitUntilExit()
            watchdog.cancel()
            try Task.checkCancellation()
            return ProcessResult(status: status, output: output.text, error: error.text)
        } onCancel: { process.stop() }
    }
}

final class LineBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.withLock { lines.append(line) } }
    var text: String { lock.withLock { lines.joined(separator: "\n") } }
}

/// A child process that reports its output line by line and can be paused and ended politely.
public final class RunningProcess: @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var waiters: [CheckedContinuation<Int32, Never>] = []
    private var status: Int32?
    private var isStopping = false
    private let done = DispatchGroup()
    private let onOutput: @Sendable (String) -> Void, onError: @Sendable (String) -> Void
    private let input = Pipe(), output = Pipe(), error = Pipe()

    public var processIdentifier: Int32 { process.processIdentifier }

    public init(path: String, arguments: [String], folder: URL? = nil, quality: QualityOfService = .userInitiated, onOutput: @escaping @Sendable (String) -> Void, onError: @escaping @Sendable (String) -> Void) {
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        process.environment = Subprocess.environment
        process.currentDirectoryURL = folder
        process.qualityOfService = quality
        process.standardInput = input
        process.standardOutput = output
        process.standardError = error
        self.onOutput = onOutput
        self.onError = onError
        // Writing "q" to a program that just ended must not end Recoden.
        _ = fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    public func start() throws {
        done.enter()
        process.terminationHandler = { [done] _ in done.leave() }
        do { try process.run() } catch { process.terminationHandler = nil; done.leave(); throw error }
        read(output, onOutput)
        read(error, onError)
        // Reports the exit only after all output has been read.
        done.notify(queue: .global()) { [self] in
            // Uncaught signals count as negative, so they differ from an exit code.
            let code = process.terminationReason == .uncaughtSignal ? -process.terminationStatus : process.terminationStatus
            let waiting = lock.withLock { () -> [CheckedContinuation<Int32, Never>] in status = code; defer { waiters = [] }; return waiters }
            waiting.forEach { $0.resume(returning: code) }
        }
    }

    private func read(_ pipe: Pipe, _ deliver: @escaping @Sendable (String) -> Void) {
        DispatchQueue.global(qos: .utility).async(group: done) {
            var rest = Data()
            while case let chunk = pipe.fileHandleForReading.availableData, !chunk.isEmpty {
                rest.append(chunk)
                while let end = rest.firstIndex(where: { $0 == 10 || $0 == 13 }) {
                    let line = String(decoding: rest[rest.startIndex..<end], as: UTF8.self)
                    rest = Data(rest[rest.index(after: end)...])
                    if !line.isEmpty { deliver(line) }
                }
            }
            if !rest.isEmpty { deliver(String(decoding: rest, as: UTF8.self)) }
        }
    }

    public func waitUntilExit() async -> Int32 {
        await withCheckedContinuation { continuation in
            let status = lock.withLock { () -> Int32? in
                if self.status == nil { waiters.append(continuation) }
                return self.status
            }
            if let status { continuation.resume(returning: status) }
        }
    }

    public func suspend() { signal(SIGSTOP) }
    public func resume() { signal(SIGCONT) }
    /// Only ever signals the process this object started, and not once it has ended.
    private func signal(_ number: Int32) { if process.isRunning { kill(process.processIdentifier, number) } }

    /// Asks FFmpeg to finish its file, then insists: `q`, SIGTERM after 3 seconds, SIGKILL after 3 more.
    public func stop() {
        guard process.isRunning, lock.withLock({ defer { isStopping = true }; return !isStopping }) else { return }
        signal(SIGCONT)
        var key = UInt8(ascii: "q")
        _ = write(input.fileHandleForWriting.fileDescriptor, &key, 1)
        DispatchQueue.global().asyncAfter(deadline: .now() + 3) { [self] in signal(SIGTERM) }
        DispatchQueue.global().asyncAfter(deadline: .now() + 6) { [self] in signal(SIGKILL) }
    }
}

/// Notes which programs run and which unfinished files exist, so that the next launch can clean up
/// after a crash. It ends only processes it can prove are Recoden's.
public final class Journal: @unchecked Sendable {
    struct Entry: Codable, Equatable { var owner: Int32, ownerStart: Double, pid: Int32? = nil, start: Double? = nil, path: String? = nil, files: [String] }
    private let url: URL?
    private let lock = NSLock()
    private var entries: [UUID: Entry] = [:]
    private static let owner = ProcessInfo.processInfo.processIdentifier
    private static let ownerStart = startTime(owner) ?? 0

    public init(url: URL?) { self.url = url }

    func begin(_ id: UUID, files: [URL]) { update { $0[id] = Entry(owner: Self.owner, ownerStart: Self.ownerStart, files: files.map(\.filePath)) } }
    func add(_ id: UUID, file: URL) { update { $0[id]?.files.append(file.filePath) } }
    func running(_ id: UUID, _ pid: Int32?) { update { $0[id]?.pid = pid; $0[id]?.start = pid.flatMap(Self.startTime); $0[id]?.path = pid.flatMap(Self.path) } }
    func end(_ id: UUID) { update { $0[id] = nil } }

    private func update(_ change: (inout [UUID: Entry]) -> Void) {
        lock.withLock {
            change(&entries)
            guard let url else { return }
            if entries.isEmpty { try? FileManager.default.removeItem(at: url) } else if let data = try? JSONEncoder().encode(Array(entries.values)) { try? data.write(to: url, options: .atomic) }
        }
    }

    /// Call once, before anything runs.
    public func cleanUp() {
        guard let url, let data = try? Data(contentsOf: url), let old = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        for entry in old {
            // Another copy of Recoden is still at work.
            if let start = Self.startTime(entry.owner), abs(start - entry.ownerStart) < 1 { continue }
            if let pid = entry.pid, let start = entry.start, let path = entry.path, Self.path(pid) == path, let now = Self.startTime(pid), abs(now - start) < 0.01 { kill(pid, SIGKILL) }
            for file in entry.files where Naming.isTemporary(URL(filePath: file)) { try? FileManager.default.removeItem(atPath: file) }
        }
        try? FileManager.default.removeItem(at: url)
    }

    static func startTime(_ pid: Int32) -> Double? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return Double(info.pbi_start_tvsec) + Double(info.pbi_start_tvusec) / 1_000_000
    }
    static func path(_ pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: 4 * Int(MAXPATHLEN))
        return proc_pidpath(pid, &buffer, UInt32(buffer.count)) > 0 ? String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self) : nil
    }
}
