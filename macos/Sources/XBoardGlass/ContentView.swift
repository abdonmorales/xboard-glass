import ChessCore
import SwiftUI

struct ContentView: View {
    @Bindable var model: GameModel

    var body: some View {
        VStack(spacing: 12) {
            PlayerRow(model: model, color: model.flipped ? .white : .black)
            BoardView(model: model)
                .overlay { overlays }
            PlayerRow(model: model, color: model.flipped ? .black : .white)
            NavigationControls(model: model)
        }
        .padding(20)
        .frame(minWidth: 440, maxWidth: .infinity, minHeight: 560, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
        .inspector(isPresented: $model.showInspector) {
            InspectorView(model: model)
                .inspectorColumnWidth(min: 240, ideal: 290, max: 420)
        }
        .navigationTitle(model.tags["Event"] ?? "Chess")
        .navigationSubtitle(status)
        .toolbar { toolbar }
        .sheet(isPresented: $model.showNewGame) { NewGameSheet(model: model) }
        .alert("Couldn’t Complete That", isPresented: Binding(get: { model.errorMessage != nil },
                                              set: { if !$0 { model.errorMessage = nil } })) {
            if model.engineFailed && !model.enginePath.isEmpty {
                Button("Restart Engine") { model.startEngine() }
            }
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.errorMessage ?? "")
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first, url.pathExtension.lowercased() == "pgn" else { return false }
            model.open(url)
            return true
        }
    }

    private var status: String {
        if !model.atEnd { return "Reviewing move \(model.viewPly) of \(model.game.plyCount)" }
        if let result = model.result { return "\(result.headline) · \(result.reason)" }
        if model.thinking { return "Computer is thinking…" }
        return model.position.turn == .white ? "White to move" : "Black to move"
    }

    /// Transient choices that float over the board.
    @ViewBuilder
    private var overlays: some View {
        if model.pendingPromotion != nil {
            PromotionPicker(model: model)
        } else if let result = model.result, model.atEnd, !model.resultDismissed {
            VStack(spacing: 6) {
                Text(result.headline).font(.title.bold())
                Text(result.reason).foregroundStyle(.secondary)
                HStack {
                    Button("Review") { model.resultDismissed = true }
                        .buttonStyle(.glass)
                    Button("New Game…") { model.showNewGame = true }
                        .buttonStyle(.glassProminent)
                }
                .padding(.top, 8)
            }
            .padding(24)
            // A standard material, so the glass buttons are not stacked on glass.
            .background(.regularMaterial, in: .rect(cornerRadius: 24))
        }
    }

    // Toolbar items are grouped by function; the system supplies their glass.
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            Button("New Game", systemImage: "plus") { model.showNewGame = true }
                .help("New Game (⌘N)")
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItemGroup(placement: .primaryAction) {
            Button("Take Back", systemImage: "arrow.uturn.backward") { model.takeBack() }
                .disabled(model.game.plyCount == 0)
                .help("Take Back (⌘Z)")
            Button("Flip Board", systemImage: "arrow.up.arrow.down") { model.flipped.toggle() }
                .help("Flip Board (⌥⌘F)")
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            Toggle("Analyze", systemImage: "waveform.path.ecg", isOn: $model.analyzing)
                .help("Analyze with the engine (⇧⌘A)")
        }
        ToolbarSpacer(.fixed, placement: .primaryAction)
        ToolbarItem(placement: .primaryAction) {
            Toggle("Inspector", systemImage: "sidebar.trailing", isOn: $model.showInspector)
                .help("Show or hide moves and analysis (⌥⌘I)")
        }
    }
}

struct PlayerRow: View {
    let model: GameModel
    let color: PieceColor

    var body: some View {
        let active = model.result == nil && model.game.last.turn == color
        HStack(spacing: 8) {
            Circle()
                .fill(color == .white ? Color.white : Color.black)
                .overlay(Circle().strokeBorder(.secondary, lineWidth: 1))
                .frame(width: 12, height: 12)
                .accessibilityLabel(color == .white ? "White" : "Black")
            Text(model.name(of: color)).font(.headline).lineLimit(1)
            if active {
                Text("to move").font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if let seconds = model.remaining[color] {
                Text(Self.format(seconds))
                    .font(.title2.monospacedDigit().weight(active ? .semibold : .regular))
                    .foregroundStyle(seconds < 20 ? Color.red : active ? .primary : .secondary)
            }
        }
        .frame(height: 28)
    }

    static func format(_ seconds: Double) -> String {
        if seconds < 20 { return String(format: "0:%04.1f", seconds) }
        let total = Int(seconds.rounded(.up))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// A floating control cluster: one glass container so the buttons render and blend together.
struct NavigationControls: View {
    let model: GameModel

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 8) {
                button("First Move", "backward.end.fill", to: 0, disabled: model.viewPly == 0)
                button("Previous Move", "chevron.backward", to: model.viewPly - 1, disabled: model.viewPly == 0)
                button("Next Move", "chevron.forward", to: model.viewPly + 1, disabled: model.atEnd)
                button("Last Move", "forward.end.fill", to: model.game.plyCount, disabled: model.atEnd)
            }
        }
    }

    private func button(_ title: String, _ symbol: String, to ply: Int, disabled: Bool) -> some View {
        Button { model.show(ply: ply) } label: {
            Image(systemName: symbol).frame(width: 28, height: 22)
        }
        .buttonStyle(.glass)
        .controlSize(.large)
        .disabled(disabled)
        .help(title)
        .accessibilityLabel(title)
    }
}

struct PromotionPicker: View {
    let model: GameModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.25)
                .onTapGesture { model.pendingPromotion = nil }
            GlassEffectContainer(spacing: 10) {
                HStack(spacing: 10) {
                    ForEach([PieceKind.queen, .rook, .bishop, .knight], id: \.self) { kind in
                        Button { model.promote(to: kind) } label: {
                            PieceArt.image(Piece(model.position.turn, kind))
                                .resizable().frame(width: 52, height: 52)
                                .padding(8)
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.circle)
                        .accessibilityLabel("Promote to \(PieceArt.name(kind))")
                    }
                }
            }
        }
        .background {
            // Escape cancels.
            Button("Cancel") { model.pendingPromotion = nil }
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }
}
