import Darwin
import Foundation

/// Decides where a result goes and what it is called. A file that exists is never replaced.
public enum Naming {
    /// Names may not contain a slash, or start with a dot.
    public static func clean(_ name: String) -> String {
        var result = name.components(separatedBy: CharacterSet(charactersIn: "/:").union(.controlCharacters).union(.newlines)).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        while result.hasPrefix(".") { result.removeFirst() }
        // File systems allow 255 bytes. The rest is for numbers and the extension.
        while result.utf8.count > 200 { result.removeLast() }
        return result.isEmpty ? "Untitled" : result
    }

    public static func baseName(source: URL, presetName: String?, suffix: String = "") -> String {
        var name = source.deletingPathExtension().lastPathComponent
        if let presetName, !presetName.isEmpty { name += " (\(presetName))" }
        return clean(name + suffix)
    }

    /// name.ext, or "name 2.ext" and so on while that exists.
    public static func free(_ name: String, extension ext: String, in folder: URL, exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.filePath) }) -> URL {
        var number = 1
        while true {
            let title = number == 1 ? name : "\(name) \(number)"
            let url = folder.appending(path: ext.isEmpty ? title : "\(title).\(ext)")
            if !exists(url) { return url }
            number += 1
        }
    }

    /// A hidden name in the same folder, so that finishing is a rename and not a copy.
    public static func temporary(for folder: URL, extension ext: String) -> URL {
        folder.appending(path: ".recoden-\(UUID().uuidString)" + (ext.isEmpty ? "" : ".\(ext)"))
    }
    public static func isTemporary(_ url: URL) -> Bool { url.lastPathComponent.hasPrefix(".recoden-") }

    /// Gives a finished file its name in one step, and picks another name if something took it meanwhile.
    public static func publish(_ temporary: URL, as name: String, extension ext: String, in folder: URL) throws -> URL {
        for _ in 0..<1000 {
            let target = free(name, extension: ext, in: folder)
            if renamex_np(temporary.filePath, target.filePath, UInt32(RENAME_EXCL)) == 0 { return target }
            switch errno {
            case EEXIST: continue
            // Some network and memory card file systems cannot rename exclusively. moveItem refuses to replace, too.
            case ENOTSUP, EINVAL: try FileManager.default.moveItem(at: temporary, to: target); return target
            default: throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        }
        throw POSIXError(.EEXIST)
    }

    /// The folder of a file relative to the folder that was dropped, to recreate it in the output.
    public static func relativeFolder(of file: URL, in root: URL) -> String {
        let parts = file.deletingLastPathComponent().standardizedFileURL.pathComponents, base = root.standardizedFileURL.pathComponents
        guard parts.starts(with: base) else { return "" }
        return parts.dropFirst(base.count).joined(separator: "/")
    }
}
