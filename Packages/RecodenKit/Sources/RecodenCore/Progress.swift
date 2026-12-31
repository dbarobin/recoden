import Foundation

public struct ProgressUpdate: Hashable, Sendable {
    public var seconds: Double?
    public var fps: Double?
    public var speed: Double?
    public var bytes: Int64?
    public var isEnd = false
    public init() {}
}

/// Collects the `key=value` lines of `-progress pipe:1` until `progress=` closes a report.
public struct ProgressParser: Sendable {
    private var current = ProgressUpdate()
    public init() {}

    public mutating func feed(_ line: String) -> ProgressUpdate? {
        guard let split = line.firstIndex(of: "=") else { return nil }
        let value = line[line.index(after: split)...].trimmingCharacters(in: .whitespaces)
        switch line[..<split] {
        // "N/A" until the first packet has been written.
        case "out_time_us": current.seconds = Double(value).map { max(0, $0 / 1_000_000) }
        case "fps": current.fps = Double(value)
        case "speed": current.speed = Double(value.hasSuffix("x") ? String(value.dropLast()) : value)
        case "total_size": current.bytes = Int64(value)
        case "progress":
            current.isEnd = value == "end"
            defer { current = ProgressUpdate() }
            return current
        default: break
        }
        return nil
    }
}

/// Smooths the remaining time, which would otherwise jump with every report.
public struct RemainingTime: Sendable {
    private var rate: Double?
    private var last: (fraction: Double, date: Date)?
    public init() {}

    public mutating func update(_ fraction: Double, at date: Date) -> Double? {
        if let last {
            let elapsed = date.timeIntervalSince(last.date)
            guard elapsed >= 0.2 else { return rate.flatMap { $0 > 0 ? max(0, 1 - fraction) / $0 : nil } }
            let current = max(0, fraction - last.fraction) / elapsed
            rate = rate.map { $0 * 0.8 + current * 0.2 } ?? current
        }
        last = (fraction, date)
        return rate.flatMap { $0 > 1e-7 ? max(0, 1 - fraction) / $0 : nil }
    }
    /// After a pause the time that went by must not count.
    public mutating func restart() { last = nil }
}
