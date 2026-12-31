import AppKit
import RecodenCore

let help = """
Adds files to Recoden and converts them.

  recoden [options] <file or folder>...

  -p, --preset <name>   preset or group, by id or name (default: the one chosen in the app)
  -n, --no-start        only add the files
      --presets         list the presets and groups
  -v, --version         print the version
  -h, --help            print this help

  recoden film.mkv --preset hevc
"""

func fail(_ message: String) -> Never { FileHandle.standardError.write(Data("recoden: \(message)\n".utf8)); exit(2) }

/// The app this program is part of, also when it is started through a link.
let app: URL? = {
    let own = Bundle.main.executableURL?.resolvingSymlinksInPath()
    let folder = own?.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    return folder?.pathExtension == "app" ? folder : NSWorkspace.shared.urlForApplication(withBundleIdentifier: Links.bundleID)
}()

var request = ExternalRequest()
var arguments = CommandLine.arguments.dropFirst()
var takesOptions = true
while let argument = arguments.popFirst() {
    if takesOptions, argument.hasPrefix("-") {
        switch argument {
        case "--": takesOptions = false
        case "-h", "--help": print(help); exit(0)
        case "-v", "--version": print(app.flatMap { Bundle(url: $0)?.infoDictionary?["CFBundleShortVersionString"] as? String } ?? "unknown"); exit(0)
        case "--presets":
            let library = Library.load(SupportFolder().library)
            for preset in library.presets { print(preset.id.padding(toLength: 38, withPad: " ", startingAt: 0), preset.name.isEmpty ? preset.formatTitle : preset.name) }
            for group in library.groups { print(group.id.padding(toLength: 38, withPad: " ", startingAt: 0), group.name) }
            exit(0)
        case "-n", "--no-start": request.starts = false
        case "-p", "--preset":
            guard let name = arguments.popFirst() else { fail("--preset needs a name") }
            request.preset = name
        default: fail("unknown option \(argument)")
        }
    } else {
        let file = URL(filePath: argument).standardizedFileURL
        guard FileManager.default.fileExists(atPath: file.filePath) else { fail("no such file: \(argument)") }
        request.files.append(file)
    }
}
guard !request.files.isEmpty else { print(help); exit(2) }
guard let app else { fail("Recoden.app was not found") }

let configuration = NSWorkspace.OpenConfiguration()
var failure: String?
var isDone = false
NSWorkspace.shared.open([request.url], withApplicationAt: app, configuration: configuration) { _, error in
    let text = error?.localizedDescription
    DispatchQueue.main.async { failure = text; isDone = true }
}
while !isDone { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05)) }
if let failure { fail(failure) }
