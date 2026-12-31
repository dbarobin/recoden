import AppKit
import Foundation
import IOKit
import IOKit.pwr_mgt
import QuickLookThumbnailing
import RecodenCore
import ServiceManagement

/// Keeps the Mac awake while it is held. The display may still turn off.
@MainActor
final class WakeLock {
    private var id: IOPMAssertionID = 0
    var isHeld = false {
        didSet {
            guard isHeld != oldValue else { return }
            if isHeld { IOPMAssertionCreateWithName(kIOPMAssertionTypePreventUserIdleSystemSleep as CFString, IOPMAssertionLevel(kIOPMAssertionLevelOn), "Recoden is converting" as CFString, &id) } else { IOPMAssertionRelease(id); id = 0 }
        }
    }
}

public enum SystemActions {
    /// Puts the Mac to sleep, like the item in the Apple menu.
    @discardableResult
    public static func sleep() -> Bool {
        let port = IOPMFindPowerManagement(mach_port_t(MACH_PORT_NULL))
        guard port != 0 else { return false }
        defer { IOServiceClose(port) }
        return IOPMSleepSystem(port) == kIOReturnSuccess
    }

    // MARK: Opening at login

    public static var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    public static var loginNeedsApproval: Bool { SMAppService.mainApp.status == .requiresApproval }
    public static func setOpensAtLogin(_ on: Bool) throws { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
    public static func openLoginSettings() { SMAppService.openSystemSettingsLoginItems() }
}

public enum Thumbnails {
    /// A small picture of a file, from Quick Look or else from FFmpeg, which knows more formats.
    public static func make(_ url: URL, kind: MediaKind, engine: Engine?, size: CGFloat = 360) async -> CGImage? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size), scale: 1, representationTypes: .thumbnail)
        if let picture = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { return picture.cgImage }
        guard kind == .video || kind == .audio, let engine else { return nil }
        let file = FileManager.default.temporaryDirectory.appending(path: "recoden-thumb-\(UUID().uuidString).jpg")
        defer { try? FileManager.default.removeItem(at: file) }
        for start in kind == .video ? ["3", "0"] : ["0"] {
            let arguments = ["-v", "error", "-y", "-nostdin", "-ss", start, "-i", "file:" + url.filePath, "-an", "-frames:v", "1", "-vf", "scale=\(Int(size)):-2", "-update", "1", file.filePath]
            if let result = try? await Subprocess.run(engine.ffmpeg, arguments, timeout: 20), result.status == 0, let picture = try? ImagePipeline.load(file, limit: Int(size)) { return picture }
        }
        return nil
    }
}

/// Adds results to Music or TV with AppleScript. Values travel as arguments and never become script text.
public enum AppleMedia {
    public struct Failure: Error { public let message: String }

    public static func accepts(_ url: URL) -> Bool { isMusic(url) || ["mp4", "m4v", "mov"].contains(url.pathExtension.lowercased()) }
    static func isMusic(_ url: URL) -> Bool { ["mp3", "m4a", "m4b", "aac", "wav", "aiff"].contains(url.pathExtension.lowercased()) }

    static let musicScript = """
    on run argv
        with timeout of 120 seconds
            tell application "Music"
                set theTrack to add (POSIX file (item 1 of argv))
                if (item 3 of argv) is not "" then set genre of theTrack to item 3 of argv
                if (item 2 of argv) is not "" then
                    if exists user playlist (item 2 of argv) then duplicate theTrack to user playlist (item 2 of argv)
                end if
                return POSIX path of (get location of theTrack)
            end tell
        end timeout
    end run
    """
    static let tvScript = """
    on run argv
        with timeout of 300 seconds
            tell application "TV"
                set theTrack to add (POSIX file (item 1 of argv))
                if (item 2 of argv) is "movie" then set media kind of theTrack to movie
                if (item 2 of argv) is "tvShow" then set media kind of theTrack to TV show
                if (item 2 of argv) is "homeVideo" then set media kind of theTrack to home video
                if (item 3 of argv) is not "" then set genre of theTrack to item 3 of argv
                return POSIX path of (get location of theTrack)
            end tell
        end timeout
    end run
    """
    static let playlistScript = """
    tell application "Music" to set theNames to name of (every user playlist whose smart is false and special kind is none)
    set AppleScript's text item delimiters to linefeed
    return theNames as text
    """

    private static func run(_ script: String, _ arguments: [String]) async throws -> String {
        let result = try await Subprocess.run("/usr/bin/osascript", ["-e", script] + (arguments.isEmpty ? [] : ["--"] + arguments), timeout: 330)
        guard result.status == 0 else { throw Failure(message: result.error) }
        return result.output.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Returns whether the app made its own copy.
    public static func add(_ url: URL, settings: Settings.AppleMedia) async throws -> Bool {
        let location = isMusic(url) ? try await run(musicScript, [url.filePath, settings.playlist, settings.genre]) : try await run(tvScript, [url.filePath, settings.kind.rawValue, settings.genre])
        return !location.isEmpty && URL(filePath: location).resolvingSymlinksInPath() != url.resolvingSymlinksInPath()
    }

    public static func playlists() async throws -> [String] {
        var seen = Set<String>()
        return try await run(playlistScript, []).split(whereSeparator: \.isNewline).map(String.init).filter { seen.insert($0).inserted }
    }
}
