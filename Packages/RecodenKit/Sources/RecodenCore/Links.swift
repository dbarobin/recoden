import Foundation

public enum Links {
    public static let repository = URL(string: "https://github.com/dbarobin/recoden")!
    public static let issues = repository.appending(path: "issues")
    public static let releases = repository.appending(path: "releases")
    public static let license = repository.appending(path: "blob/main/LICENSE")
    public static let privacy = URL(string: "https://github.com/dbarobin/recoden#privacy")!
    public static let sponsors = URL(string: "https://github.com/sponsors/dbarobin")!
    public static let donation = URL(string: "https://ko-fi.com/robinwen")!
    public static let latestRelease = URL(string: "https://api.github.com/repos/dbarobin/recoden/releases/latest")!
    public static let ffmpeg = URL(string: "https://ffmpeg.org/legal.html")!
    public static let staticBuild = URL(string: "https://github.com/eugeneware/ffmpeg-static")!
    public static let homebrew = URL(string: "https://brew.sh")!
    public static let bundleID = "io.github.dbarobin.recoden"
}

/// Where Recoden keeps its own files.
public struct SupportFolder: Sendable {
    public let url: URL
    public init(url: URL? = nil) { self.url = url ?? URL.applicationSupportDirectory.appending(path: "Recoden") }
    public var bin: URL { url.appending(path: "bin") }
    public var library: URL { url.appending(path: "library.json") }
    public var history: URL { url.appending(path: "history.sqlite") }
    public var journal: URL { url.appending(path: "running.json") }

    public func create() throws {
        for folder in [url, bin] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]) }
    }
}
