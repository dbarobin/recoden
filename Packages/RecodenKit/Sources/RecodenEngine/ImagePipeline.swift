import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO
import RecodenCore
import UniformTypeIdentifiers

/// Reads and writes pictures with ImageIO, which has HEIF and AVIF whatever FFmpeg was built with.
enum ImagePipeline {
    static func convert(_ options: ImageOptions, source: URL, output: URL) throws {
        guard let type = options.format.typeIdentifier else { throw Issue(.webPMissing) }
        guard let input = CGImageSourceCreateWithURL(source as CFURL, nil), CGImageSourceGetCount(input) > 0 else { throw Issue(.unreadable) }
        let index = CGImageSourceGetPrimaryImageIndex(input)
        guard let properties = CGImageSourceCopyPropertiesAtIndex(input, index, nil) as? [CFString: Any], let width = properties[kCGImagePropertyPixelWidth] as? Int, let height = properties[kCGImagePropertyPixelHeight] as? Int else { throw Issue(.unsupportedImage) }
        guard let target = CGImageDestinationCreateWithURL(output as CFURL, type as CFString, 1, nil) else { throw Issue(.unsupportedImage) }

        let longest = max(width, height), limit = min(options.maxDimension.map { max(16, $0) } ?? longest, longest)
        var settings: [CFString: Any] = [:]
        if options.format.usesQuality { settings[kCGImageDestinationLossyCompressionQuality] = Double(options.quality) / 100 }
        if !options.keepsColorProfile { settings[kCGImageDestinationOptimizeColorForSharing] = true }
        let hasAlpha = properties[kCGImagePropertyHasAlpha] as? Bool == true

        if options.keepsMetadata, !(hasAlpha && options.format == .jpeg) {
            if limit < longest { settings[kCGImageDestinationImageMaxPixelSize] = limit }
            CGImageDestinationAddImageFromSource(target, input, index, settings as CFDictionary)
        } else {
            // Drawn upright, since the orientation is metadata too.
            CGImageDestinationAddImage(target, try upright(input, index, limit: limit, onWhite: options.format == .jpeg && hasAlpha), settings as CFDictionary)
        }
        guard CGImageDestinationFinalize(target) else { throw Issue(.unsupportedImage) }
    }

    static func upright(_ input: CGImageSource, _ index: Int, limit: Int, onWhite: Bool = false) throws -> CGImage {
        guard let image = CGImageSourceCreateThumbnailAtIndex(input, index, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: limit] as CFDictionary) else { throw Issue(.unsupportedImage) }
        guard onWhite, let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: image.colorSpace.flatMap { $0.model == .rgb ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return image }
        let frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(gray: 1, alpha: 1)
        context.fill(frame)
        context.draw(image, in: frame)
        return context.makeImage() ?? image
    }

    static func load(_ url: URL, limit: Int = 8192) throws -> CGImage {
        guard let input = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(input) > 0 else { throw Issue(.unreadable) }
        return try upright(input, CGImageSourceGetPrimaryImageIndex(input), limit: limit)
    }

    static func write(_ image: CGImage, _ type: String, to url: URL, quality: Double = 0.9) throws {
        guard let target = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil) else { throw Issue(.unsupportedImage) }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(target) else { throw Issue(.unsupportedImage) }
    }

    /// The format a recolored picture is written in: its own where possible.
    static func replacementFormat(_ source: URL) -> ImageFormat {
        switch source.pathExtension.lowercased() {
        case "jpg", "jpeg": .jpeg
        case "heic", "heif": .heif
        case "avif": .avif
        case "tif", "tiff": .tiff
        default: .png
        }
    }

    static func replaceColor(_ options: ColorReplaceOptions, source: URL, output: URL) throws {
        let image = try load(source, limit: 16384), table = ColorTable(options)
        let filter = CIFilter.colorCubeWithColorSpace()
        filter.inputImage = CIImage(cgImage: image)
        filter.cubeDimension = Float(table.size)
        filter.cubeData = table.data
        filter.colorSpace = CGColorSpace(name: CGColorSpace.sRGB)
        let context = CIContext(), frame = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let result = filter.outputImage, let drawn = context.createCGImage(result, from: frame, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB)) else { throw Issue(.unsupportedImage) }
        try write(drawn, replacementFormat(source).typeIdentifier!, to: output)
    }

    /// The still behind an audio film: the picture whole and centered, over a soft enlargement of itself.
    static func backdrop(_ picture: CGImage?, size: PixelSize, to url: URL) throws {
        let frame = CGRect(x: 0, y: 0, width: size.width, height: size.height), space = CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: size.width, height: size.height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { throw Issue(.badSize) }
        func place(_ image: CGImage, filling: Bool) -> CGRect {
            let ratio = (frame.width / Double(image.width), frame.height / Double(image.height)), factor = filling ? max(ratio.0, ratio.1) : min(ratio.0, ratio.1)
            let (width, height) = (Double(image.width) * factor, Double(image.height) * factor)
            return CGRect(x: (frame.width - width) / 2, y: (frame.height - height) / 2, width: width, height: height)
        }
        context.interpolationQuality = .high
        if let picture {
            let input = CIImage(cgImage: picture)
            if let blurred = CIContext().createCGImage(input.clampedToExtent().applyingGaussianBlur(sigma: Double(max(picture.width, picture.height)) / 24).cropped(to: input.extent), from: input.extent) { context.draw(blurred, in: place(blurred, filling: true)) }
            context.setFillColor(CGColor(srgbRed: 0.06, green: 0.075, blue: 0.09, alpha: 0.35))
            context.fill(frame)
            context.draw(picture, in: place(picture, filling: false))
        } else {
            let colors = [CGColor(srgbRed: 0.17, green: 0.36, blue: 0.52, alpha: 1), CGColor(srgbRed: 0.06, green: 0.075, blue: 0.09, alpha: 1)] as CFArray
            context.drawLinearGradient(CGGradient(colorsSpace: space, colors: colors, locations: [0, 1])!, start: CGPoint(x: 0, y: frame.height), end: CGPoint(x: frame.width, y: 0), options: [])
        }
        guard let result = context.makeImage() else { throw Issue(.badSize) }
        try write(result, "public.png", to: url)
    }
}
