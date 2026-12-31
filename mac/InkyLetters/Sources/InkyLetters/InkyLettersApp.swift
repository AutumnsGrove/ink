import SwiftUI

@main
struct InkyLettersApp: App {
    @StateObject private var model = ReaderModel()

    var body: some Scene {
        WindowGroup("Inky Letters") {
            ReaderView(model: model)
                .preferredColorScheme(.dark)
                .frame(minWidth: 760, minHeight: 520)
        }
        .defaultSize(width: 1040, height: 700)
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New note") {
                    model.openCapture(destination: .note)
                }
                .keyboardShortcut("n", modifiers: .command)
            }
        }
    }
}
