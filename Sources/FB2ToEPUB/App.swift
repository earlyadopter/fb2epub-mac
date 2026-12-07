import AppKit
import SwiftUI

@main
struct FB2ToEPUBApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Window("FB2 to EPUB", id: "main") {
            ContentView(queue: .shared)
                .frame(minWidth: 360, minHeight: 240)
        }
        .defaultSize(width: 460, height: 480)
        .windowResizability(.contentMinSize)
    }
}

/// Receives files dropped on the Dock icon and "Open With" from Finder.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        ConversionQueue.shared.enqueue(urls)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
