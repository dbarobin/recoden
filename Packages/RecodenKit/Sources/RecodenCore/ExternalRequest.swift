import Foundation

/// What another app may ask for: recoden://add?path=/Users/me/film.mkv&preset=hevc&start=0
///
/// Any web page can open such an address. It can therefore only name files that are already on this
/// Mac and a preset, and never a folder to write to or an FFmpeg option.
public struct ExternalRequest: Hashable, Sendable {
    public enum Page: String, Sendable { case main, workshop, history, settings }
    public var files: [URL] = []
    /// The id or the name of a preset or group.
    public var preset: String?
    /// False keeps the files waiting. It cannot start files if Settings says otherwise.
    public var starts = true
    public var page: Page?
    public init(files: [URL] = [], preset: String? = nil, starts: Bool = true, page: Page? = nil) { self.files = files; self.preset = preset; self.starts = starts; self.page = page }

    public static let scheme = "recoden"
    static let maxFiles = 1000

    public init?(_ url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        switch (parts.host ?? "").lowercased() {
        case "add", "convert":
            for item in parts.queryItems ?? [] {
                guard let value = item.value, !value.isEmpty else { continue }
                switch item.name.lowercased() {
                case "path", "file":
                    let file = value.hasPrefix("file://") ? URL(string: value) : value.hasPrefix("/") || value.hasPrefix("~/") ? URL(filePath: value.expandedPath) : nil
                    if let file, file.isFileURL, file.host().map({ $0.isEmpty || $0 == "localhost" }) ?? true, files.count < Self.maxFiles { files.append(file.standardizedFileURL) }
                case "preset": preset = value
                case "start": starts = value != "0" && value.lowercased() != "false"
                default: break
                }
            }
            if files.isEmpty { page = .main }
        case let host: page = Page(rawValue: host) ?? .main
        }
    }

    public var url: URL {
        var parts = URLComponents()
        parts.scheme = Self.scheme
        parts.host = page?.rawValue ?? "add"
        if page == nil {
            parts.queryItems = files.map { URLQueryItem(name: "path", value: $0.filePath) } + (preset.map { [URLQueryItem(name: "preset", value: $0)] } ?? []) + (starts ? [] : [URLQueryItem(name: "start", value: "0")])
            // URLComponents leaves "+" alone, which some readers take for a space.
            parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        }
        return parts.url!
    }
}
