import SwiftUI

@main
struct TwindeckApp: App {
    @NSApplicationDelegateAdaptor(StudioAppDelegate.self) private var appDelegate
    @StateObject private var studio = StudioModel()

    var body: some Scene {
        Window("Twindeck", id: "studio") {
            StudioView(studio: studio)
                .preferredColorScheme(.dark)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1190, height: 800)
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Load Deck A Song…") { studio.openAudio(.a, stemOnly: false) }
                    .keyboardShortcut("o", modifiers: .command)
                Button("Load Deck B Song…") { studio.openAudio(.b, stemOnly: false) }
                    .keyboardShortcut("o", modifiers: [.command, .shift])
                Button("Export Mix…") { studio.export() }
                    .keyboardShortcut("e", modifiers: .command)
                    .disabled(studio.duration <= 0 || studio.exporting)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo Mix Edit") { studio.undo() }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(!studio.canUndo)
                Button("Redo Mix Edit") { studio.redo() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(!studio.canRedo)
            }
        }
    }
}

final class StudioAppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillTerminate(_ notification: Notification) {
        AudioFiles.discardScratch()
    }
}
