import AppKit
import RecodenCore
import SwiftUI

/// The "Optical Slate" palette. No color in it is red, and nothing outside this file names one.
public enum Theme {
    public struct Token: Sendable, Equatable {
        public let light: UInt32
        public let dark: UInt32
        public var color: Color { Color(nsColor: nsColor) }
        public var nsColor: NSColor {
            NSColor(name: nil) { NSColor(hex: $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light) }
        }
    }

    enum Tokens {
        static let background = Token(light: 0xF5F6F8, dark: 0x0F1317)
        static let surface = Token(light: 0xFFFFFF, dark: 0x171D23)
        static let raised = Token(light: 0xEBEEF2, dark: 0x202831)
        static let border = Token(light: 0xDCE1E7, dark: 0x26303A)
        static let ink = Token(light: 0x18222B, dark: 0xE4EAF0)
        static let secondary = Token(light: 0x56616E, dark: 0x96A3B0)
        static let brand = Token(light: 0x2B5B84, dark: 0x6DAAD9)
        static let onBrand = Token(light: 0xFFFFFF, dark: 0x0C1822)
        static let active = Token(light: 0x1D7280, dark: 0x53BAC9)
        static let success = Token(light: 0x1E755F, dark: 0x4FC0A1)
        static let image = Token(light: 0x3D5A99, dark: 0x7C9BD6)
        static let document = Token(light: 0x4A6274, dark: 0x8CA7BC)
        static let off = Token(light: 0xD3DAE2, dark: 0x2C3742)
        static let amber = Token(light: 0x9F6B1E, dark: 0xE0AA53)
        /// The same amber, dark enough for small text on its wash.
        static let amberInk = Token(light: 0x875812, dark: 0xE0AA53)
        static let amberWash = Token(light: 0xFBF2E2, dark: 0x292116)
        static let bronze = Token(light: 0x7A5936, dark: 0xC89D6B)
        static let bronzeWash = Token(light: 0xF3EBE1, dark: 0x282119)

        static let all: [(String, Token)] = [("background", background), ("surface", surface), ("raised", raised), ("border", border), ("ink", ink), ("secondary", secondary), ("brand", brand), ("onBrand", onBrand), ("active", active), ("success", success),
                                             ("image", image), ("document", document), ("off", off), ("amber", amber), ("amberInk", amberInk), ("amberWash", amberWash), ("bronze", bronze), ("bronzeWash", bronzeWash)]
        /// Text and what it stands on. A test holds these to WCAG AA.
        static let pairs: [(Token, Token)] = [(ink, background), (ink, surface), (ink, raised), (secondary, background), (secondary, surface), (brand, surface), (onBrand, brand), (active, surface), (success, surface), (image, surface), (document, surface), (amberInk, amberWash), (amberInk, surface), (bronze, bronzeWash), (bronze, surface)]
    }

    public static let background = Tokens.background.color, surface = Tokens.surface.color, raised = Tokens.raised.color, border = Tokens.border.color
    public static let ink = Tokens.ink.color, secondary = Tokens.secondary.color
    public static let brand = Tokens.brand.color, onBrand = Tokens.onBrand.color
    public static let active = Tokens.active.color, success = Tokens.success.color, image = Tokens.image.color, document = Tokens.document.color, off = Tokens.off.color
    /// Warnings, pauses and missing encoders.
    public static let amber = Tokens.amber.color, amberInk = Tokens.amberInk.color, amberWash = Tokens.amberWash.color
    /// Failures and removal.
    public static let bronze = Tokens.bronze.color, bronzeWash = Tokens.bronzeWash.color

    static let cardRadius: CGFloat = 14, innerRadius: CGFloat = 10, controlRadius: CGFloat = 8
    static let spring = Animation.spring(response: 0.34, dampingFraction: 0.84)
    /// The light that leaves the prism.
    static let prism = LinearGradient(colors: [image, brand, active, success], startPoint: .leading, endPoint: .trailing)
}

extension NSColor {
    convenience init(hex: UInt32) { self.init(srgbRed: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255, alpha: 1) }
}
extension Color {
    init(hex: UInt32) { self.init(nsColor: NSColor(hex: hex)) }
    var hex: UInt32 {
        guard let color = NSColor(self).usingColorSpace(.sRGB) else { return 0 }
        func part(_ value: CGFloat) -> UInt32 { UInt32((min(1, max(0, value)) * 255).rounded()) }
        return part(color.redComponent) << 16 | part(color.greenComponent) << 8 | part(color.blueComponent)
    }
}

extension MediaKind {
    var color: Color { switch self { case .video: Theme.active; case .audio: Theme.success; case .image: Theme.image; case .document: Theme.document } }
    var symbol: String { switch self { case .video: "film"; case .audio: "waveform"; case .image: "photo"; case .document: "doc.richtext" } }
}
extension Preset.Kind {
    var media: MediaKind { switch self { case .video: .video; case .audio: .audio; case .image: .image } }
}
extension WorkshopTool {
    var color: Color {
        switch self {
        case .pdfFilter, .ipCamera: Theme.document
        case .audioToVideo, .metadata: Theme.success
        case .colorReplace: Theme.image
        case .fileCutter, .hls: Theme.active
        case .webOptimize, .multiPreset: Theme.brand
        }
    }
    @MainActor var title: String { tr("tool.\(rawValue)") }
    @MainActor var summary: String { tr("tool.\(rawValue).hint") }
}
extension JobStatus {
    var color: Color { switch self { case .waiting: Theme.secondary; case .running: Theme.active; case .paused: Theme.amberInk; case .completed: Theme.success; case .failed: Theme.amberInk; case .cancelled: Theme.bronze } }
    var symbol: String { switch self { case .waiting: "clock"; case .running: "arrow.triangle.2.circlepath"; case .paused: "pause"; case .completed: "checkmark"; case .failed: "exclamationmark"; case .cancelled: "slash.circle" } }
    @MainActor var title: String { tr("status.\(rawValue)") }
}

@MainActor func name(of preset: Preset) -> String { preset.name.isEmpty ? tr("preset.\(preset.id)") : preset.name }
