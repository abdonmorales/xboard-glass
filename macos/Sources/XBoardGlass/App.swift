import AppKit
import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Needed when started with `swift run` rather than from the bundle.
        NSApp.setActivationPolicy(.regular)
    }
    var model: GameModel?
    // With unsaved moves, closing the window keeps the app and the game; the Dock reopens it.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(model?.hasUnsavedMoves ?? false)
    }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model?.confirmDiscard() ?? true ? .terminateNow : .terminateCancel
    }
}

@main
struct XBoardGlassApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = GameModel()

    var body: some Scene {
        Window("XBoard", id: "main") {
            ContentView(model: model)
                .onAppear {
                    delegate.model = model
                    model.windowOpened()
                }
                .onDisappear { model.windowClosed() }
        }
        .defaultSize(width: 1000, height: 760)
        .commands { GameCommands(model: model) }

        Settings { SettingsView(model: model) }
    }
}

/// Every toolbar action is also in the menu bar.
struct GameCommands: Commands {
    @Bindable var model: GameModel

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("New Game…") { model.showNewGame = true }.keyboardShortcut("n")
            Button("Open…") { model.open() }.keyboardShortcut("o")
        }
        CommandGroup(replacing: .saveItem) {
            Button("Save Game…") { model.save() }.keyboardShortcut("s")
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Take Back") { model.takeBack() }.keyboardShortcut("z")
                .disabled(model.game.plyCount == 0)
        }
        CommandGroup(after: .pasteboard) {
            Divider()
            Button("Copy Position (FEN)") { model.copyFEN() }.keyboardShortcut("c", modifiers: [.command, .shift])
            Button("Paste Position or Game") { model.pastePosition() }.keyboardShortcut("v", modifiers: [.command, .shift])
        }
        CommandGroup(before: .sidebar) {
            Toggle("Show Inspector", isOn: $model.showInspector).keyboardShortcut("i", modifiers: [.command, .option])
            Button("Flip Board") { model.flipped.toggle() }.keyboardShortcut("f", modifiers: [.command, .option])
            Divider()
        }
        CommandMenu("Game") {
            Toggle("Analyze", isOn: $model.analyzing).keyboardShortcut("a", modifiers: [.command, .shift])
            Divider()
            Button("First Move") { model.show(ply: 0) }.keyboardShortcut(.upArrow)
                .disabled(model.viewPly == 0)
            Button("Previous Move") { model.show(ply: model.viewPly - 1) }.keyboardShortcut(.leftArrow)
                .disabled(model.viewPly == 0)
            Button("Next Move") { model.show(ply: model.viewPly + 1) }.keyboardShortcut(.rightArrow)
                .disabled(model.atEnd)
            Button("Last Move") { model.show(ply: model.game.plyCount) }.keyboardShortcut(.downArrow)
                .disabled(model.atEnd)
            Divider()
            Button("Resign") { model.resign() }.disabled(model.result != nil || model.game.plyCount == 0)
        }
    }
}
