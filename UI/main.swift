import Cocoa

MainActor.assumeIsolated {
    let app = NSApplication.shared
    let delegate = PaperRailAppDelegate()
    app.delegate = delegate
    app.run()
}
