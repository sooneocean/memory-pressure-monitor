import AppKit
import Dispatch

// SwiftPM treats `main.swift` as a nonisolated entry point.  Enter the main
// actor before constructing any AppKit-owned state, then hand control to the
// normal application run loop.
Task { @MainActor in
    let application = NSApplication.shared
    let delegate = AppDelegate()
    application.delegate = delegate
    application.setActivationPolicy(.accessory)
    application.run()
}

dispatchMain()
