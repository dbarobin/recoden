import CryptoKit
import Foundation
import RecodenCore

/// A working pair of ffmpeg and ffprobe, and what they can do.
public struct Engine: Hashable, Sendable {
    public enum Source: String, Sendable { case custom, managed, bundled, homebrew, system }
    public var ffmpeg: String
    public var ffprobe: String
    public var source: Source
    public var probeVersion: String
    public var capabilities: EngineCapabilities
    public init(ffmpeg: String, ffprobe: String, source: Source, probeVersion: String, capabilities: EngineCapabilities) {
        self.ffmpeg = ffmpeg; self.ffprobe = ffprobe; self.source = source; self.probeVersion = probeVersion; self.capabilities = capabilities
    }

    public func probe(_ url: URL) async throws -> MediaInfo { try MediaInfo(json: try await probeJSON(url)) }

    public func probeJSON(_ url: URL) async throws -> Data {
        let raw = ["264", "h264", "avc"].contains(url.pathExtension.lowercased()) ? ["-f", "h264"] : ["265", "h265", "hevc"].contains(url.pathExtension.lowercased()) ? ["-f", "hevc"] : []
        let result = try await Subprocess.run(ffprobe, ["-v", "error"] + raw + ["-print_format", "json", "-show_format", "-show_streams", "-show_chapters", "file:" + url.filePath], timeout: 60)
        guard result.status == 0 else { throw Issue.diagnose(result.error.components(separatedBy: "\n"), status: result.status) }
        return Data(result.output.utf8)
    }
}

/// Finds the engine: a path the user chose, then Recoden's own folder, the app bundle, and Homebrew.
public struct EngineLocator: Sendable {
    let support: SupportFolder
    let bundled: URL?
    let homebrew: [String]

    /// `ffmpeg-full` comes first, because it has the subtitle and WebP support the standard formula leaves out.
    public static let homebrewFolders = ["/opt/homebrew/opt/ffmpeg-full/bin", "/usr/local/opt/ffmpeg-full/bin", "/opt/homebrew/bin", "/usr/local/bin"]
    public init(support: SupportFolder, bundled: URL? = Bundle.main.bundleURL.appending(path: "Contents/Helpers"), homebrew: [String] = homebrewFolders) {
        self.support = support; self.bundled = bundled; self.homebrew = homebrew
    }

    public enum Failure: Error, Equatable { case notFound, doesNotRun(String) }

    func candidates(_ settings: Settings.Engine) -> [(String, String, Engine.Source)] {
        // A chosen path that does not work is reported instead of silently replaced.
        if !settings.ffmpegPath.isEmpty {
            let path = settings.ffmpegPath.expandedPath
            let probe = settings.ffprobePath.isEmpty ? URL(filePath: path).deletingLastPathComponent().appending(path: "ffprobe").filePath : settings.ffprobePath.expandedPath
            return [(path, probe, .custom)]
        }
        func pair(_ folder: String, _ source: Engine.Source) -> (String, String, Engine.Source) { (folder + "/ffmpeg", settings.ffprobePath.isEmpty ? folder + "/ffprobe" : settings.ffprobePath.expandedPath, source) }
        var result = [pair(support.bin.filePath.trimmingSuffix("/"), .managed)]
        if let bundled { result.append(pair(bundled.filePath.trimmingSuffix("/"), .bundled)) }
        return result + homebrew.map { pair($0, .homebrew) } + [pair("/usr/bin", .system)]
    }

    public func locate(_ settings: Settings.Engine) async throws -> Engine {
        var broken: String?
        for (ffmpeg, ffprobe, source) in candidates(settings) {
            guard FileManager.default.isExecutableFile(atPath: ffmpeg) else { continue }
            guard FileManager.default.isExecutableFile(atPath: ffprobe) else { broken = broken ?? ffprobe; continue }
            guard let engine = await inspect(ffmpeg, ffprobe, source) else { broken = broken ?? ffmpeg; continue }
            return engine
        }
        if let broken { throw Failure.doesNotRun(broken) }
        if !settings.ffmpegPath.isEmpty { throw Failure.doesNotRun(settings.ffmpegPath) }
        throw Failure.notFound
    }

    func inspect(_ ffmpeg: String, _ ffprobe: String, _ source: Engine.Source) async -> Engine? {
        func ask(_ path: String, _ arguments: String...) async -> String? {
            guard let result = try? await Subprocess.run(path, arguments, timeout: 30), result.status == 0 else { return nil }
            return result.output
        }
        guard let version = await ask(ffmpeg, "-version").flatMap(EngineCapabilities.version), let probeVersion = await ask(ffprobe, "-version").flatMap(EngineCapabilities.version) else { return nil }
        async let encoders = ask(ffmpeg, "-hide_banner", "-encoders"), filters = ask(ffmpeg, "-hide_banner", "-filters"), muxers = ask(ffmpeg, "-hide_banner", "-muxers")
        async let accelerators = ask(ffmpeg, "-hide_banner", "-hwaccels"), bitstream = ask(ffmpeg, "-hide_banner", "-bsfs"), scale = ask(ffmpeg, "-hide_banner", "-h", "filter=scale")
        var result = EngineCapabilities()
        result.version = version
        result.encoders = EngineCapabilities.names(in: await encoders ?? "")
        result.filters = EngineCapabilities.names(in: await filters ?? "")
        result.muxers = EngineCapabilities.names(in: await muxers ?? "")
        result.accelerators = EngineCapabilities.plainNames(in: await accelerators ?? "")
        result.bitstreamFilters = EngineCapabilities.plainNames(in: await bitstream ?? "")
        let options = await scale ?? ""
        result.scalerConvertsHDR = options.contains("out_transfer") && options.contains("out_primaries")
        result.webPTool = Self.webPTool
        return result.encoders.isEmpty ? nil : Engine(ffmpeg: ffmpeg, ffprobe: ffprobe, source: source, probeVersion: probeVersion, capabilities: result)
    }

    public static var brew: String? { ["/opt/homebrew/bin/brew", "/usr/local/bin/brew"].first(where: FileManager.default.isExecutableFile) }
    public static var webPTool: String? { ["/opt/homebrew/bin/cwebp", "/usr/local/bin/cwebp"].first(where: FileManager.default.isExecutableFile) }
}

extension String {
    func trimmingSuffix(_ suffix: String) -> String { hasSuffix(suffix) ? String(dropLast(suffix.count)) : self }
}

/// Installs FFmpeg after the user asked for it, from Homebrew or from a build whose SHA-256 is checked.
public struct EngineInstaller: Sendable {
    public enum Failure: Error, Equatable { case noAsset, noChecksum, checksumMismatch, download(Int), doesNotRun, noHomebrew, homebrew(String) }

    struct Release: Decodable, Sendable {
        struct Asset: Decodable, Sendable { let name: String, browser_download_url: URL, digest: String? }
        let tag_name: String, assets: [Asset]
    }
    private let support: SupportFolder
    public init(support: SupportFolder) { self.support = support }

    static var architecture: String {
        #if arch(arm64)
        "arm64"
        #else
        "x64"
        #endif
    }

    /// ffmpeg.org publishes no build for macOS. This third-party one is widely used.
    static let latest = URL(string: "https://api.github.com/repos/eugeneware/ffmpeg-static/releases/latest")!

    public func installManaged(progress: @escaping @Sendable (Double) -> Void) async throws {
        try support.create()
        var request = URLRequest(url: Self.latest, timeoutInterval: 20)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        try Self.check(response)
        let release = try JSONDecoder().decode(Release.self, from: data)
        let work = support.bin.appending(path: ".install-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }

        // Both are ready before either is put in place.
        var files: [(String, URL)] = []
        for (index, tool) in ["ffprobe", "ffmpeg"].enumerated() {
            guard let asset = release.assets.first(where: { $0.name == "\(tool)-darwin-\(Self.architecture)" }) else { throw Failure.noAsset }
            guard let digest = asset.digest, digest.hasPrefix("sha256:"), digest.count == 71 else { throw Failure.noChecksum }
            let (download, response) = try await URLSession.shared.download(from: asset.browser_download_url, delegate: DownloadProgress { progress((Double(index) + $0) / 2) })
            try Self.check(response)
            let file = work.appending(path: tool)
            try FileManager.default.moveItem(at: download, to: file)
            guard try Self.sha256(of: file) == digest.dropFirst(7) else { throw Failure.checksumMismatch }
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.filePath)
            guard let result = try? await Subprocess.run(file.filePath, ["-version"], timeout: 60), result.status == 0 else { throw Failure.doesNotRun }
            files.append((tool, file))
        }
        for (tool, file) in files {
            let target = support.bin.appending(path: tool)
            if FileManager.default.fileExists(atPath: target.filePath) { _ = try FileManager.default.replaceItemAt(target, withItemAt: file) } else { try FileManager.default.moveItem(at: file, to: target) }
        }
    }

    static func check(_ response: URLResponse) throws {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else { throw Failure.download(status) }
    }

    public static func sha256(of url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let chunk = try handle.read(upToCount: 1 << 20), !chunk.isEmpty { hash.update(data: chunk) }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    public func installWithHomebrew(_ formula: String) async throws {
        guard let brew = EngineLocator.brew else { throw Failure.noHomebrew }
        let result = try await Subprocess.run(brew, ["install", "--formula", formula], timeout: 3600)
        guard result.status == 0 else { throw Failure.homebrew(String(result.error.suffix(400))) }
    }

    public func removeManaged() throws {
        for name in ["ffmpeg", "ffprobe"] {
            let url = support.bin.appending(path: name)
            if FileManager.default.fileExists(atPath: url.filePath) { try FileManager.default.removeItem(at: url) }
        }
    }
}

final class DownloadProgress: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    private let report: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?
    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [report] progress, _ in report(progress.fractionCompleted) }
    }
}
