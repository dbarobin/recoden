import AppKit
import RecodenUI

let app = NSApplication.shared
let coordinator = AppCoordinator()
app.delegate = coordinator
app.setActivationPolicy(.regular)
app.run()
