import ChessCore
import SwiftUI

struct NewGameSheet: View {
    let model: GameModel
    @State private var setup: GameSetup
    @Environment(\.dismiss) private var dismiss

    init(model: GameModel) {
        self.model = model
        _setup = State(initialValue: model.setup)
    }

    var body: some View {
        Form {
            Picker("Opponent", selection: $setup.opponent) {
                ForEach(Opponent.allCases) { Text($0.rawValue).tag($0) }
            }
            if setup.opponent == .engine {
                Picker("Play as", selection: $setup.humanColor) {
                    Text("White").tag(PieceColor.white)
                    Text("Black").tag(PieceColor.black)
                }
                .pickerStyle(.segmented)
                Toggle("Full strength", isOn: $setup.fullStrength)
                if !setup.fullStrength {
                    LabeledContent("Rating") {
                        HStack {
                            Slider(value: $setup.elo, in: 1350...3150, step: 50)
                                .accessibilityLabel("Engine rating")
                            Text("\(Int(setup.elo))").monospacedDigit()
                        }
                    }
                }
            }
            Picker("Time", selection: $setup.timeControl) {
                ForEach(TimeControl.allCases) { Text($0.rawValue).tag($0) }
            }
            if model.hasUnsavedMoves {
                Text("The current game has unsaved moves. Starting a new game discards them.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .frame(width: 420)
        .fixedSize(horizontal: false, vertical: true)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel", role: .cancel) { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Start Game") {
                    model.newGame(setup)
                    dismiss()
                }
            }
        }
    }
}

struct SettingsView: View {
    @Bindable var model: GameModel

    var body: some View {
        Form {
            LabeledContent("UCI engine") {
                Text(model.enginePath.isEmpty ? "None" : model.enginePath)
                    .textSelection(.enabled).lineLimit(1).truncationMode(.middle)
            }
            Button("Choose Engine…") {
                let panel = NSOpenPanel()
                panel.directoryURL = URL(fileURLWithPath: "/opt/homebrew/bin")
                if panel.runModal() == .OK, let url = panel.url {
                    model.enginePath = url.path
                    model.startEngine()
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
    }
}
