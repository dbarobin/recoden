import Foundation
import Observation
import RecodenCore

/// Asks GitHub for the latest release: when told to, or once a day if the user turned that on.
@MainActor @Observable
public final class UpdateChecker {
    public struct Release: Equatable, Sendable { public let version: String, page: URL, disk: URL?, sums: URL? }
    public enum State: Equatable { case idle, checking, upToDate, available(Release), failed }
    public enum Download: Equatable { case none, running(Double), done(URL), failed }
    public private(set) var state = State.idle
    public private(set) var download = Download.none
    public init() {}

    public static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"

    private struct Answer: Decodable {
        struct Asset: Decodable { let name: String, browser_download_url: URL }
        let tag_name: String, html_url: URL, assets: [Asset]
    }

    public func check() async {
        guard state != .checking else { return }
        state = .checking
        do {
            var request = URLRequest(url: Links.latestRelease, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, response) = try await URLSession.shared.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            // No release has been published yet.
            if status == 404 { return state = .upToDate }
            guard status == 200 else { return state = .failed }
            let answer = try JSONDecoder().decode(Answer.self, from: data)
            func trusted(_ url: URL?) -> URL? { url?.scheme == "https" && url?.host() == "github.com" ? url : nil }
            guard let latest = Version(answer.tag_name), let current = Version(Self.version), let page = trusted(answer.html_url) else { return state = .failed }
            func asset(_ matches: (String) -> Bool) -> URL? { trusted(answer.assets.first { matches($0.name) }?.browser_download_url) }
            state = latest > current ? .available(Release(version: answer.tag_name, page: page, disk: asset { $0.hasSuffix(".dmg") }, sums: asset { $0 == "SHA256SUMS.txt" })) : .upToDate
        } catch { state = .failed }
    }

    /// Saves the disk image to Downloads after comparing its checksum. Installing stays with the user.
    public func fetch(_ release: Release) async {
        guard let disk = release.disk, let sums = release.sums, download != .running(0) else { return }
        download = .running(0)
        do {
            let (list, first) = try await URLSession.shared.data(from: sums)
            try EngineInstaller.check(first)
            let name = disk.lastPathComponent
            guard let expected = Self.checksum(of: name, in: String(decoding: list, as: UTF8.self)) else { return download = .failed }
            let (file, second) = try await URLSession.shared.download(from: disk, delegate: DownloadProgress { [weak self] fraction in Task { @MainActor in if case .running = self?.download { self?.download = .running(fraction) } } })
            defer { try? FileManager.default.removeItem(at: file) }
            try EngineInstaller.check(second)
            guard try EngineInstaller.sha256(of: file) == expected else { return download = .failed }
            let target = Naming.free((name as NSString).deletingPathExtension, extension: "dmg", in: .downloadsDirectory)
            try FileManager.default.moveItem(at: file, to: target)
            download = .done(target)
        } catch { download = .failed }
    }

    nonisolated static func checksum(of name: String, in list: String) -> String? {
        for line in list.split(whereSeparator: \.isNewline) {
            let parts = line.split(whereSeparator: \.isWhitespace)
            if parts.count == 2, parts[0].count == 64, parts[1] == name || parts[1] == "*" + name { return parts[0].lowercased() }
        }
        return nil
    }
}
