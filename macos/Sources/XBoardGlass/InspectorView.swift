import ChessCore
import SwiftUI

struct InspectorView: View {
    @Bindable var model: GameModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            analysis.padding()
            Divider()
            moveList.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var analysis: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Analysis").font(.headline)
                Spacer()
                Toggle("Analyze", isOn: $model.analyzing)
                    .toggleStyle(.switch).controlSize(.small).labelsHidden()
            }
            if model.analyzing || model.thinking {
                HStack(alignment: .firstTextBaseline) {
                    Text(model.analysis.score.isEmpty ? "…" : model.analysis.score)
                        .font(.title2.monospacedDigit().bold())
                    Spacer()
                    if model.analysis.depth > 0 {
                        Text("Depth \(model.analysis.depth)").font(.caption).foregroundStyle(.secondary)
                    }
                }
                // Hidden while you play, so the engine's thinking does not give you hints.
                if model.analyzing {
                    Gauge(value: model.analysis.whiteShare) { Text("White advantage") }
                        .gaugeStyle(.accessoryLinearCapacity)
                        .labelsHidden()
                    Text(model.analysis.line)
                        .font(.callout).foregroundStyle(.secondary)
                        .lineLimit(4, reservesSpace: true)
                        .textSelection(.enabled)
                }
            } else {
                Text("Turn on to see the engine’s evaluation of the position on the board.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var rows: [(number: Int, white: Int?, black: Int?)] {
        var rows: [(number: Int, white: Int?, black: Int?)] = []
        for ply in 0..<model.game.plyCount {
            let position = model.game.positions[ply]
            if position.turn == .white || rows.isEmpty {
                rows.append((position.fullmoveNumber, nil, nil))
            }
            if position.turn == .white { rows[rows.count - 1].white = ply }
            else { rows[rows.count - 1].black = ply }
        }
        return rows
    }

    @ViewBuilder
    private var moveList: some View {
        if model.game.plyCount == 0 {
            ContentUnavailableView("No Moves Yet", systemImage: "list.number",
                                   description: Text("Moves appear here as you play."))
        } else {
            ScrollViewReader { proxy in
                List(rows, id: \.number) { row in
                    HStack {
                        Text("\(row.number).")
                            .monospacedDigit().foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                        cell(row.white)
                        cell(row.black)
                    }
                    .listRowSeparator(.hidden)
                    .id(row.number)
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .onChange(of: model.viewPly) {
                    guard model.viewPly > 0 else { return }
                    proxy.scrollTo(model.game.positions[model.viewPly - 1].fullmoveNumber)
                }
            }
        }
    }

    @ViewBuilder
    private func cell(_ ply: Int?) -> some View {
        if let ply {
            let current = model.viewPly == ply + 1
            Button { model.show(ply: ply + 1) } label: {
                Text(model.game.san[ply])
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(current ? Color.accentColor.opacity(0.25) : .clear, in: .rect(cornerRadius: 6))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(current ? .isSelected : [])
        } else {
            Text("…").foregroundStyle(.tertiary).frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
