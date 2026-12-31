// Uses the built app with a real mouse: every control is found through Accessibility, clicked through the
// window server, and judged by what happens next. Unit tests and pictures cannot see a control that is drawn but dead.
//   scripts/click-test.sh [Recoden.app]
import AppKit

let pid = Int32(CommandLine.arguments[1])!, files = URL(filePath: CommandLine.arguments[2]), appURL = URL(filePath: CommandLine.arguments[3])
let app = AXUIElementCreateApplication(pid)
var failures = 0

func value(_ element: AXUIElement, _ name: String) -> AnyObject? { var result: AnyObject?; return AXUIElementCopyAttributeValue(element, name as CFString, &result) == .success ? result : nil }
func text(_ element: AXUIElement) -> [String] { ["AXTitle", "AXDescription", "AXValue", "AXHelp"].compactMap { value(element, $0) as? String }.filter { !$0.isEmpty } }
func frame(_ element: AXUIElement) -> CGRect {
    var point = CGPoint.zero, size = CGSize.zero
    if let raw = value(element, "AXPosition") { AXValueGetValue(raw as! AXValue, .cgPoint, &point) }
    if let raw = value(element, "AXSize") { AXValueGetValue(raw as! AXValue, .cgSize, &size) }
    return CGRect(origin: point, size: size)
}
func all(_ root: AXUIElement, _ depth: Int = 0) -> [AXUIElement] {
    guard depth < 30 else { return [] }
    return [root] + ((value(root, "AXChildren") as? [AXUIElement]) ?? []).filter { (value($0, "AXRole") as? String) != "AXMenuBar" }.flatMap { all($0, depth + 1) }
}
func windows() -> [AXUIElement] { (value(app, "AXWindows") as? [AXUIElement]) ?? [] }
func elements() -> [AXUIElement] { windows().flatMap { all($0) } }
/// By its whole name, or by the first part of "name, detail".
func find(_ name: String, role: String? = nil) -> AXUIElement? {
    elements().first { element in
        (role == nil || value(element, "AXRole") as? String == role) && text(element).contains { $0 == name || $0.hasPrefix(name + ", ") } && frame(element).width > 0
    }
}
func wait(_ seconds: Double = 6, _ condition: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if condition() { return true }; usleep(120_000) }
    return condition()
}
func post(_ type: CGEventType, _ point: CGPoint) { CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(60_000) }
/// Never clicks into another app: the frontmost window at the point has to be Recoden's.
func click(_ point: CGPoint) -> Bool {
    NSRunningApplication(processIdentifier: pid)?.activate()
    guard wait(3, {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as! [[String: Any]]
        let top = list.first { window in
            let layer = window[kCGWindowLayer as String] as! Int
            return (layer == 0 || window[kCGWindowOwnerPID as String] as! Int32 == pid) && CGRect(dictionaryRepresentation: window[kCGWindowBounds as String] as! CFDictionary)!.contains(point)
        }
        return top?[kCGWindowOwnerPID as String] as? Int32 == pid
    }) else { print("      another window covers \(point)"); return false }
    let old = CGEvent(source: nil)!.location
    post(.mouseMoved, CGPoint(x: point.x - 2, y: point.y)); post(.mouseMoved, point); usleep(150_000)
    post(.leftMouseDown, point); post(.leftMouseUp, point); post(.mouseMoved, old)
    return true
}
func check(_ name: String, _ passed: Bool) { print(passed ? "  ok    " : "  FAILED", name); if !passed { failures += 1 } }
/// Clicks the control and waits for its effect.
func press(_ name: String, role: String? = "AXButton", _ expectation: String, _ seconds: Double = 6, _ condition: () -> Bool) {
    guard wait(5, { find(name, role: role) != nil }), find(name, role: role) != nil else {
        check("\(name): not found", false)
        for element in elements() where text(element).contains(where: { $0.contains(name) }) { print("        there is", value(element, "AXRole") ?? "?" as AnyObject, text(element), frame(element)) }
        return
    }
    // Opening and filtering are animated.
    usleep(400_000)
    guard let element = find(name, role: role) else { check("\(name): went away", false); return }
    let box = frame(element)
    guard click(CGPoint(x: box.midX, y: box.midY)) else { check("\(name): cannot be clicked", false); return }
    let passed = wait(seconds, condition)
    check("\(name) → \(expectation)", passed)
    if !passed { print("        clicked", text(element), box) }
}
func open(_ names: String...) {
    let done = DispatchSemaphore(value: 0)
    NSWorkspace.shared.open(names.map { files.appending(path: $0) }, withApplicationAt: appURL, configuration: NSWorkspace.OpenConfiguration()) { _, _ in done.signal() }
    done.wait(); usleep(700_000)
}
func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: files.appending(path: name).path) }

if CommandLine.arguments.contains("--tree") {
    for element in elements() { let words = text(element); if !words.isEmpty || value(element, "AXRole") as? String == "AXButton" { print(value(element, "AXRole") as? String ?? "?", words, frame(element)) } }
    exit(0)
}

func gone(_ name: String) -> Bool { find(name) == nil }
func has(_ part: String) -> Bool { elements().contains { text($0).contains { $0.contains(part) } } }
func cancelAll() { press("Clear list", "the list is empty") { has("Nothing to convert") } }

print("First launch")
press("Get Started", "the welcome sheet closes") { gone("Get Started") }

print("Top bar, with an empty list and with files")
press("Preset", "the presets open") { has("Edit Presets") }
press("Image", "only image presets are left") { find("MP4 (HEVC)", role: "AXButton") == nil }
press("WebP", "WebP is chosen") { find("Preset").map { text($0).contains("WebP") } == true && !has("Edit Presets") }
open("picture.png")
press("Start", "the picture is converted") { exists("picture.webp") }
press("Preset", "the presets open again") { has("Edit Presets") }
press("All", "all presets are back") { find("MP4 (HEVC)", role: "AXButton") != nil }
press("MP4 (HEVC)", "HEVC is chosen") { find("Preset").map { text($0).contains { $0.contains("HEVC") } } == true && !has("Edit Presets") }
cancelAll()

print("A longer conversion")
open("film.mov")
press("Start", "it runs") { has("Converting 1") }
press("Pause", "it pauses") { has("Paused 1") }
press("Start", "it goes on") { has("Converting 1") }
cancelAll()
check("nothing half finished stays", wait(5) { !exists("film.mp4") && ((try? FileManager.default.contentsOfDirectory(atPath: files.path).count) == 3) })

print("Windows and sheets")
press("Help", "the guide opens") { find("Done") != nil }
press("Done", "the guide closes") { gone("Done") }
press("Workshop", "the drawer opens") { has("PDF Filter") }
press("Apply PDF Filter", "the tool opens") { find("Cancel") != nil }
press("Cancel", "the tool closes") { gone("Cancel") }
press("Close", "the drawer closes") { !has("PDF Filter") }
press("History", "the window opens") { windows().count == 2 }
press("Settings", "the window opens") { windows().count == 3 }
for page in ["Apple Media Apps", "History", "Workshop", "Engines", "Privacy", "Advanced", "Updates", "Debug", "Donate", "About", "General"] {
    press(page, "the page opens") { find(page, role: "AXStaticText") != nil }
}
print(failures == 0 ? "All clicks work" : "\(failures) failed")
exit(failures == 0 ? 0 : 1)
