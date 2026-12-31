import Foundation
import PDFKit
import Quartz
import RecodenCore

/// Filters PDFs with Quartz, the way Preview does. Pictures are reduced or recolored; text stays
/// text, and links and bookmarks stay where they are.
enum PDFPipeline {
    /// Returns false if the source was already smaller, in which case the output is a copy of it.
    static func run(_ options: PDFFilterOptions, source: URL, output: URL) throws -> Bool {
        guard let document = PDFDocument(url: source) else { throw Issue(.unsupportedPDF) }
        guard !document.isLocked else { throw Issue(.lockedPDF) }
        guard let filter = QuartzFilter(properties: properties(options)) else { throw Issue(.unsupportedPDF) }
        guard document.write(to: output, withOptions: [PDFDocumentWriteOption(rawValue: "QuartzFilter"): filter]), let result = PDFDocument(url: output), result.pageCount == document.pageCount else { throw Issue(.unsupportedPDF) }
        if options.filter == .compress, output.fileSize >= source.fileSize {
            try FileManager.default.removeItem(at: output)
            try FileManager.default.copyItem(at: source, to: output)
            return false
        }
        return true
    }

    static func properties(_ options: PDFFilterOptions) -> [String: Any] {
        let images: [String: Any] = ["Compression Quality": Double(min(max(options.quality, 5), 100)) / 100, "ImageCompression": "ImageJPEGCompress",
                                     "ImageScaleSettings": ["ImageResolution": min(max(options.dpi, 36), 600), "ImageScaleInterpolate": true, "ImageSizeMax": 8192, "ImageSizeMin": 0]]
        var colors: [String: Any] = [:]
        var data: [String: Any] = [:]
        // The filters that come with macOS carry the color profiles these effects need.
        if let name = [.gray: "Gray Tone", .sepia: "Sepia Tone", .blackAndWhite: "Black & White"][options.filter],
           let own = NSDictionary(contentsOfFile: "/System/Library/Filters/\(name).qfilter")?["FilterData"] as? [String: Any] {
            data = own
            colors = own["ColorSettings"] as? [String: Any] ?? [:]
        }
        if options.filter == .compress || options.compressesToo { colors["ImageSettings"] = images }
        data["ColorSettings"] = colors
        return ["Domains": ["Applications": true], "FilterType": 1, "Name": "Recoden", "FilterData": data]
    }
}
