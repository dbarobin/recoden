import Foundation

/// The color replacement as a table for Core Image, with the same measure FFmpeg's `colorkey` uses.
public struct ColorTable: Sendable {
    public let size: Int
    public let data: Data

    public init(_ options: ColorReplaceOptions, size: Int = 64) {
        self.size = size
        func parts(_ color: UInt32) -> SIMD3<Float> { SIMD3(Float(color >> 16 & 0xFF), Float(color >> 8 & 0xFF), Float(color & 0xFF)) / 255 }
        let from = parts(options.from), to = parts(options.to)
        var values = [Float]()
        values.reserveCapacity(size * size * size * 4)
        let last = Float(size - 1)
        for b in 0..<size { for g in 0..<size { for r in 0..<size {
            let color = SIMD3(Float(r), Float(g), Float(b)) / last
            let keep = Self.keep(color, from, options)
            let mixed = color * keep + to * (1 - keep)
            values += [mixed.x, mixed.y, mixed.z, 1]
        } } }
        data = values.withUnsafeBufferPointer { Data(buffer: $0) }
    }

    /// 0 where the color is replaced, 1 where it stays.
    static func keep(_ color: SIMD3<Float>, _ key: SIMD3<Float>, _ options: ColorReplaceOptions) -> Float {
        let d = color - key, distance = ((d * d).sum() / 3).squareRoot()
        let similarity = Float(options.tolerance / 100), blend = Float(options.smoothness / 100)
        return blend > 0.0001 ? min(1, max(0, (distance - similarity) / blend)) : distance > similarity ? 1 : 0
    }
}
