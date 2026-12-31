import AppKit
import SwiftUI

@main
struct InkyLettersApp: App {
    @StateObject private var model = ReaderModel()
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        WindowGroup("Inky Letters", id: "main") {
            ReaderView(model: model)
                .preferredColorScheme(.dark)
                .frame(minWidth: 760, minHeight: 520)
                .background(WindowOpener(appDelegate: appDelegate))
        }
        .defaultSize(width: 1040, height: 700)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New note") {
                    model.openCapture(destination: .note)
                }
                .keyboardShortcut("n", modifiers: .command)
                Button("New Window") {
                    appDelegate.reopenMainWindow?()
                }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            }
        }
    }
}

/// Captures SwiftUI's `openWindow` action so the AppKit delegate can open a fresh window when the Dock icon
/// is clicked after the last window was closed with the red button.
private struct WindowOpener: View {
    let appDelegate: AppDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Color.clear
            .onAppear {
                appDelegate.reopenMainWindow = { openWindow(id: "main") }
            }
    }
}

/// Keeps the Mac behaviour of a closed window: the app stays in the Dock, and clicking its icon (or File >
/// New Window) brings a window back instead of stranding the app with no way in.
@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    var reopenMainWindow: (() -> Void)?

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            if let window = sender.windows.first(where: { $0.canBecomeMain && !($0 is NSPanel) }) {
                window.makeKeyAndOrderFront(nil)
            } else {
                reopenMainWindow?()
            }
        }
        return true
    }
}
