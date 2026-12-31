import Foundation

public enum Format {
    public static func bytes(_ count: Int64) -> String { ByteCountFormatter.string(fromByteCount: max(0, count), countStyle: .file) }
    public static func percent(_ fraction: Double) -> String { "\(Int((min(1, max(0, fraction)) * 100).rounded(.down)))%" }

    /// 1:02:03, or 2:03 under an hour.
    public static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0, seconds < 1e9 else { return "–" }
        let total = Int(seconds.rounded())
        let (h, m, s) = (total / 3600, total / 60 % 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    public static func speed(_ factor: Double) -> String { factor >= 10 ? String(format: "%.0f×", factor) : String(format: "%.1f×", factor) }
    public static func fps(_ value: Double) -> String { value.rounded() == value || value >= 100 ? String(format: "%.0f", value) : String(format: "%.2f", value).replacingOccurrences(of: "0$", with: "", options: .regularExpression) }
    public static func bitRate(_ bits: Double) -> String { bits >= 1_000_000 ? String(format: "%.1f Mbps", bits / 1_000_000) : String(format: "%.0f kbps", bits / 1000) }
}

extension String {
    public var expandedPath: String { (self as NSString).expandingTildeInPath }
    public var abbreviatedPath: String { (self as NSString).abbreviatingWithTildeInPath }
}

extension URL {
    /// The path as programs and FileManager want it.
    public var filePath: String { path(percentEncoded: false) }
    public var fileSize: Int64 { ((try? FileManager.default.attributesOfItem(atPath: filePath))?[.size] as? NSNumber)?.int64Value ?? 0 }
    public var isFolder: Bool { (try? resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
}
