import AppKit
import ChessCore
import SwiftUI

/// XBoard's own piece artwork, bundled from ../svg.
@MainActor
enum PieceArt {
    private static var cache: [Piece: NSImage] = [:]

    static func image(_ piece: Piece) -> Image {
        if let cached = cache[piece] { return Image(nsImage: cached) }
        let color = piece.color == .white ? "White" : "Black"
        let file = color + name(piece.kind).capitalized
        // In the app bundle the art is in Resources; `swift run` reads it from the source tree.
        let url = Bundle.main.url(forResource: file, withExtension: "svg", subdirectory: "pieces")
            ?? URL(fileURLWithPath: #filePath).appending(path: "../../../../svg/\(file).svg").standardized
        let image = NSImage(contentsOf: url) ?? NSImage()
        cache[piece] = image
        return Image(nsImage: image)
    }

    static func name(_ kind: PieceKind) -> String {
        switch kind {
        case .pawn: "pawn"
        case .knight: "knight"
        case .bishop: "bishop"
        case .rook: "rook"
        case .queen: "queen"
        case .king: "king"
        }
    }
}

/// The board is content, so it uses solid colors; glass is kept for the controls above it.
struct BoardView: View {
    @Bindable var model: GameModel
    @State private var drag: (from: Int, location: CGPoint)?
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    private let light = Color(red: 0.93, green: 0.88, blue: 0.78)
    private let dark = Color(red: 0.55, green: 0.42, blue: 0.32)

    var body: some View {
        GeometryReader { geometry in
            let side = min(geometry.size.width, geometry.size.height)
            let cell = side / 8
            let targets = model.targets
            ZStack(alignment: .topLeading) {
                ForEach(0..<64, id: \.self) { square in
                    squareView(square, cell: cell, isTarget: targets.contains(square))
                        .position(center(square, cell: cell))
                }
                if let drag, let piece = model.position[drag.from] {
                    PieceArt.image(piece).resizable()
                        .frame(width: cell * 1.1, height: cell * 1.1)
                        .shadow(radius: 6, y: 4)
                        .position(drag.location)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: side, height: side)
            .contentShape(Rectangle())
            .gesture(dragGesture(cell: cell))
            .clipShape(.rect(cornerRadius: 10))
            .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    @ViewBuilder
    private func squareView(_ square: Int, cell: CGFloat, isTarget: Bool) -> some View {
        let isLight = (square % 8 + square / 8) % 2 == 1
        let piece = model.position[square]
        let isLast = model.lastMove.map { $0.from == square || $0.to == square } ?? false
        let inCheck = piece == Piece(model.position.turn, .king) && model.position.isCheck
        ZStack {
            Rectangle().fill(isLight ? light : dark)
            if isLast { Rectangle().fill(.yellow.opacity(0.35)) }
            if model.selection == square { Rectangle().fill(Color.accentColor.opacity(0.55)) }
            if inCheck {
                RadialGradient(colors: [.red.opacity(0.9), .red.opacity(0)], center: .center,
                               startRadius: cell * 0.2, endRadius: cell * 0.6)
                if differentiate { Rectangle().strokeBorder(.red, lineWidth: 4) }
            }
            coordinates(square, cell: cell, color: isLight ? dark : light)
            if let piece {
                PieceArt.image(piece).resizable()
                    .frame(width: cell * 0.86, height: cell * 0.86)
                    .opacity(drag?.from == square ? 0.3 : 1)
            }
            if isTarget {
                if piece == nil {
                    Circle().fill(.black.opacity(0.28)).frame(width: cell * 0.28, height: cell * 0.28)
                } else {
                    Circle().strokeBorder(.black.opacity(0.28), lineWidth: cell * 0.08)
                }
            }
        }
        .frame(width: cell, height: cell)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(square, piece: piece))
        .accessibilityValue(model.selection == square ? "selected" : isTarget ? "legal move" : "")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { model.tap(square) }
    }

    @ViewBuilder
    private func coordinates(_ square: Int, cell: CGFloat, color: Color) -> some View {
        let column = model.flipped ? 7 - square % 8 : square % 8
        let row = model.flipped ? square / 8 : 7 - square / 8
        let font = Font.system(size: max(9, cell * 0.16), weight: .semibold)
        ZStack {
            if column == 0 {
                Text(String(square / 8 + 1))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            if row == 7 {
                Text(String(Square.name(square).prefix(1)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            }
        }
        .font(font)
        .foregroundStyle(color)
        .padding(3)
    }

    private func label(_ square: Int, piece: Piece?) -> String {
        let name = Square.name(square)
        guard let piece else { return "\(name), empty" }
        return "\(name), \(piece.color == .white ? "white" : "black") \(PieceArt.name(piece.kind))"
    }

    private func center(_ square: Int, cell: CGFloat) -> CGPoint {
        let column = model.flipped ? 7 - square % 8 : square % 8
        let row = model.flipped ? square / 8 : 7 - square / 8
        return CGPoint(x: (CGFloat(column) + 0.5) * cell, y: (CGFloat(row) + 0.5) * cell)
    }

    private func square(at point: CGPoint, cell: CGFloat) -> Int? {
        let column = Int(floor(point.x / cell)), row = Int(floor(point.y / cell))
        guard (0..<8).contains(column), (0..<8).contains(row) else { return nil }
        return model.flipped ? row * 8 + (7 - column) : (7 - row) * 8 + column
    }

    /// One gesture serves both click-to-move and drag-and-drop.
    private func dragGesture(cell: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                guard hypot(value.translation.width, value.translation.height) > 4,
                      let from = square(at: value.startLocation, cell: cell), model.canMove(from: from) else { return }
                model.selection = from
                drag = (from, value.location)
            }
            .onEnded { value in
                if let current = drag {
                    drag = nil
                    if let to = square(at: value.location, cell: cell) {
                        model.attemptMove(from: current.from, to: to)
                    }
                } else if let tapped = square(at: value.location, cell: cell) {
                    model.tap(tapped)
                }
            }
    }
}
